import Foundation
import Cocoa
import AVFoundation
import Metal
import MetalFX
import CoreImage
import CoreVideo

final class CameraPipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let ciContext: CIContext
    private let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "cambar.session")
    private let videoOutputQueue = DispatchQueue(label: "cambar.video.output", qos: .userInteractive)
    private let processQueue = DispatchQueue(label: "cambar.process", qos: .userInteractive)
    private let photoQueue = DispatchQueue(label: "cambar.photo", qos: .userInitiated)

    private var isConfigured = false

    private let faceTracker = FaceTracker()
    private let filterEngine = FilterEngine()

    private var metalFXScaler: MTLFXSpatialScaler?
    private var fxInputTex: MTLTexture?
    private var fxOutputPool: [MTLTexture] = []
    private var photoFXOutputTex: MTLTexture?
    private var rawOutputPool: [MTLTexture] = []
    private var poolSlot = 0

    private let busyLock = NSLock()
    private let fxLock = NSLock()
    private static let urlLock = NSLock()
    private static var reservedPaths: Set<String> = []
    private var isProcessingFrame = false
    private var latestPixelBuffer: CVPixelBuffer?

    var onFrameReady: ((MTLTexture) -> Void)?
    var onFPSUpdate: ((Double) -> Void)?
    var onPermissionDenied: (() -> Void)?

    private var frameCounter = 0
    private var lastFPSCheck = CFAbsoluteTimeGetCurrent()

    override init() {
        guard let dev = MTLCreateSystemDefaultDevice(),
              let queue = dev.makeCommandQueue() else {
            fatalError("Metal is required for CamBar.")
        }
        self.device = dev
        self.commandQueue = queue
        self.ciContext = CIContext(mtlDevice: dev, options: [.cacheIntermediates: false])
        super.init()
        setupMetalResources()
    }

    private func setupMetalResources() {
        let inW = 1920, inH = 1080
        let fxW = 3840, fxH = 2160

        fxInputTex = makeTexture(width: inW, height: inH)
        fxOutputPool = (0..<3).compactMap { _ in makeTexture(width: fxW, height: fxH) }
        photoFXOutputTex = makeTexture(width: fxW, height: fxH)
        rawOutputPool = (0..<3).compactMap { _ in makeTexture(width: inW, height: inH) }

        if MTLFXSpatialScalerDescriptor.supportsDevice(device) {
            let desc = MTLFXSpatialScalerDescriptor()
            desc.inputWidth = inW
            desc.inputHeight = inH
            desc.outputWidth = fxW
            desc.outputHeight = fxH
            desc.colorTextureFormat = .bgra8Unorm
            desc.outputTextureFormat = .bgra8Unorm
            desc.colorProcessingMode = .perceptual
            metalFXScaler = desc.makeSpatialScaler(device: device)
        }
    }

    private func makeTexture(width: Int, height: Int) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .private
        return device.makeTexture(descriptor: desc)
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted {
                    self?.startSession()
                } else {
                    DispatchQueue.main.async { self?.onPermissionDenied?() }
                }
            }
        default:
            DispatchQueue.main.async { self.onPermissionDenied?() }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.faceTracker.reset()
        }
    }

    func openSystemVideoEffects() {
        if #available(macOS 14.0, *) {
            AVCaptureDevice.showSystemUserInterface(.videoEffects)
        }
    }

    private func startSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.configureSessionIfNeeded()
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    private func configureSessionIfNeeded() {
        guard !isConfigured else { return }
        let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified)
            ?? AVCaptureDevice.default(for: .video)
        guard let camera,
              let input = try? AVCaptureDeviceInput(device: camera) else {
            print("Could not open camera.")
            return
        }

        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        if session.canAddInput(input) {
            session.addInput(input)
        }

        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: videoOutputQueue)

        if session.canAddOutput(output) {
            session.addOutput(output)
        }
        session.commitConfiguration()
        isConfigured = true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        busyLock.lock()
        latestPixelBuffer = pixelBuffer
        if isProcessingFrame {
            busyLock.unlock()
            return
        }
        isProcessingFrame = true
        busyLock.unlock()

        let settings = AppSettings.shared
        let color = settings.colorFilter
        let quality = settings.qualityMode

        if color.needsFaceTracking {
            faceTracker.processIfNeeded(pixelBuffer: pixelBuffer)
        }

        processQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.busyLock.withLock { self.isProcessingFrame = false }
            }

            autoreleasepool {
                let face = color.needsFaceTracking ? self.faceTracker.currentFace() : nil
                let baseCI = CIImage(cvPixelBuffer: pixelBuffer).oriented(.upMirrored)

                let slot = self.poolSlot
                self.poolSlot = (self.poolSlot + 1) % 3

                let outputTex: MTLTexture?
                switch quality {
                case .uhd4k:
                    outputTex = self.renderMetalFX(baseCI: baseCI, color: color, quality: .uhd4k, face: face, slot: slot)
                case .normal:
                    outputTex = self.render1080p(baseCI: baseCI, color: color, quality: .normal, face: face, slot: slot)
                case .raw:
                    outputTex = self.render1080p(baseCI: baseCI, color: color, quality: .raw, face: face, slot: slot)
                }

                if let outputTex {
                    self.trackFPS()
                    DispatchQueue.main.async {
                        self.onFrameReady?(outputTex)
                    }
                }
            }
        }
    }

    private func renderMetalFX(baseCI: CIImage, color: ColorFilter, quality: QualityMode, face: TrackedFace?, slot: Int, customOutTex: MTLTexture? = nil) -> MTLTexture? {
        fxLock.lock()
        defer { fxLock.unlock() }

        guard let inTex = fxInputTex,
              let outTex = customOutTex ?? (fxOutputPool.count > slot ? fxOutputPool[slot] : nil),
              let scaler = metalFXScaler,
              let cb = commandQueue.makeCommandBuffer() else {
            return customOutTex == nil ? render1080p(baseCI: baseCI, color: color, quality: quality, face: face, slot: slot) : nil
        }

        let filtered = filterEngine.apply(to: baseCI, colorFilter: color, qualityMode: quality, face: face)
        let scaledTo1080 = fitCI(filtered, targetWidth: inTex.width, targetHeight: inTex.height)

        let dest = CIRenderDestination(mtlTexture: inTex, commandBuffer: cb)
        dest.colorSpace = srgbSpace
        dest.isFlipped = true
        _ = try? ciContext.startTask(toRender: scaledTo1080, to: dest)

        scaler.colorTexture = inTex
        scaler.outputTexture = outTex
        scaler.encode(commandBuffer: cb)
        cb.commit()
        cb.waitUntilCompleted()
        return outTex
    }

    private func render1080p(baseCI: CIImage, color: ColorFilter, quality: QualityMode, face: TrackedFace?, slot: Int) -> MTLTexture? {
        guard rawOutputPool.count > slot,
              let cb = commandQueue.makeCommandBuffer() else { return nil }
        let outTex = rawOutputPool[slot]
        let filtered = filterEngine.apply(to: baseCI, colorFilter: color, qualityMode: quality, face: face)
        let fitted = fitCI(filtered, targetWidth: outTex.width, targetHeight: outTex.height)
        let dest = CIRenderDestination(mtlTexture: outTex, commandBuffer: cb)
        dest.colorSpace = srgbSpace
        dest.isFlipped = true
        _ = try? ciContext.startTask(toRender: fitted, to: dest)
        cb.commit()
        cb.waitUntilCompleted()
        return outTex
    }

    private func fitCI(_ image: CIImage, targetWidth: Int, targetHeight: Int) -> CIImage {
        let ext = image.extent
        guard ext.width > 0, ext.height > 0 else { return image }
        if Int(ext.width) == targetWidth && Int(ext.height) == targetHeight && ext.origin == .zero {
            return image
        }
        let sx = CGFloat(targetWidth) / ext.width
        let sy = CGFloat(targetHeight) / ext.height
        return image
            .transformed(by: CGAffineTransform(translationX: -ext.origin.x, y: -ext.origin.y).scaledBy(x: sx, y: sy))
            .cropped(to: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
    }

    private func trackFPS() {
        frameCounter += 1
        let now = CFAbsoluteTimeGetCurrent()
        let dt = now - lastFPSCheck
        if dt >= 1.0 {
            let fps = Double(frameCounter) / dt
            frameCounter = 0
            lastFPSCheck = now
            DispatchQueue.main.async {
                self.onFPSUpdate?(fps)
            }
        }
    }

    // MARK: - Instant In-Memory Capture (Saved as Polaroid Card)

    func capturePhoto(completion: @escaping (URL?, NSImage?) -> Void) {
        let pb = busyLock.withLock { latestPixelBuffer }
        guard let pixelBuffer = pb else {
            DispatchQueue.main.async { completion(nil, nil) }
            return
        }

        let settings = AppSettings.shared
        let color = settings.colorFilter
        let quality = settings.qualityMode
        let face = color.needsFaceTracking ? faceTracker.currentFace() : nil

        photoQueue.async { [weak self] in
            guard let self else { return }
            autoreleasepool {
                let ci = CIImage(cvPixelBuffer: pixelBuffer).oriented(.upMirrored)

                let finalCI: CIImage
                if quality == .uhd4k,
                   let fxTex = self.renderMetalFX(baseCI: ci, color: color, quality: .uhd4k, face: face, slot: 0, customOutTex: self.photoFXOutputTex),
                   let fxCI = CIImage(mtlTexture: fxTex, options: [.colorSpace: self.srgbSpace])?.oriented(.downMirrored) {
                    finalCI = fxCI
                        .applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": 0.30, "inputRadius": 1.4])
                        .cropped(to: fxCI.extent)
                } else {
                    finalCI = self.filterEngine.apply(to: ci, colorFilter: color, qualityMode: quality, face: face)
                }

                guard let cg = self.ciContext.createCGImage(finalCI, from: finalCI.extent, format: .BGRA8, colorSpace: self.srgbSpace) else {
                    DispatchQueue.main.async { completion(nil, nil) }
                    return
                }

                let url = Self.nextPhotoURL()
                let nsImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                DispatchQueue.main.async {
                    completion(url, nsImage)
                }
            }
        }
    }

    static var photosDirectory: URL {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        return pictures.appendingPathComponent("CamBar", isDirectory: true)
    }

    private static func nextPhotoURL() -> URL {
        urlLock.lock()
        defer { urlLock.unlock() }

        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let stamp = fmt.string(from: Date())
        let dir = photosDirectory
        var candidate = dir.appendingPathComponent("CamBar_\(stamp).png")
        var idx = 1
        while FileManager.default.fileExists(atPath: candidate.path) || reservedPaths.contains(candidate.path) {
            candidate = dir.appendingPathComponent("CamBar_\(stamp)_\(idx).png")
            idx += 1
        }
        reservedPaths.insert(candidate.path)
        return candidate
    }
}
