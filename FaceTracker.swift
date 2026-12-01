import Foundation
import Vision
import CoreVideo
import CoreGraphics

struct TrackedFace {
    var boundingBox: CGRect     // Normalized bottom-left (0..1)
    var timestamp: CFAbsoluteTime
}

final class FaceTracker {
    private let visionQueue = DispatchQueue(label: "cambar.vision", qos: .userInitiated)
    private let lock = NSLock()
    private var inFlight = false
    private var lastSubmitTime: CFAbsoluteTime = 0
    private var smoothedFace: TrackedFace?

    func currentFace() -> TrackedFace? {
        lock.withLock {
            guard let face = smoothedFace else { return nil }
            if CFAbsoluteTimeGetCurrent() - face.timestamp > 0.75 {
                smoothedFace = nil
                return nil
            }
            return face
        }
    }

    func reset() {
        lock.withLock { smoothedFace = nil }
    }

    func processIfNeeded(pixelBuffer: CVPixelBuffer) {
        let now = CFAbsoluteTimeGetCurrent()
        var shouldRun = false
        lock.withLock {
            if !inFlight && (now - lastSubmitTime) >= 0.08 { // ~12 Hz face region tracking
                inFlight = true
                lastSubmitTime = now
                shouldRun = true
            }
        }
        guard shouldRun else { return }

        visionQueue.async { [weak self] in
            defer {
                self?.lock.withLock { self?.inFlight = false }
            }
            let request = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .upMirrored, options: [:])
            try? handler.perform([request])

            guard let obs = request.results?.max(by: {
                ($0.boundingBox.width * $0.boundingBox.height) < ($1.boundingBox.width * $1.boundingBox.height)
            }) else {
                return
            }

            let bbox = obs.boundingBox
            let alpha: CGFloat = 0.25
            let ts = CFAbsoluteTimeGetCurrent()
            self?.lock.withLock {
                if let prev = self?.smoothedFace, (ts - prev.timestamp) < 0.6 {
                    let lerped = CGRect(
                        x: prev.boundingBox.origin.x + (bbox.origin.x - prev.boundingBox.origin.x) * alpha,
                        y: prev.boundingBox.origin.y + (bbox.origin.y - prev.boundingBox.origin.y) * alpha,
                        width: prev.boundingBox.width + (bbox.width - prev.boundingBox.width) * alpha,
                        height: prev.boundingBox.height + (bbox.height - prev.boundingBox.height) * alpha
                    )
                    self?.smoothedFace = TrackedFace(boundingBox: lerped, timestamp: ts)
                } else {
                    self?.smoothedFace = TrackedFace(boundingBox: bbox, timestamp: ts)
                }
            }
        }
    }
}
