import Cocoa
import Metal

protocol CameraCanvasDelegate: AnyObject {
    func canvas(_ canvas: CameraCanvasView, didSelectMode mode: PopupMode)
    func canvasDidRequestCapture(_ canvas: CameraCanvasView)
    func canvasDidRequestTimerCapture(_ canvas: CameraCanvasView)
    func canvasDidRequestGallery(_ canvas: CameraCanvasView)
    func canvasBuildQualityMenu() -> NSMenu
    func canvasBuildFilterMenu() -> NSMenu
}

private final class PassthroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class PassthroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class CameraCanvasView: NSView {
    let previewView: MetalPreviewView
    weak var delegate: CameraCanvasDelegate?
    private let isBigWindow: Bool

    private let controlsRoot = NSView()

    // Small icon-only top-right mode toggle (Mirror | Capture)
    private let mirrorModeButton = NSButton()
    private let captureModeButton = NSButton()

    // Capture-mode controls (hidden in Mirror mode)
    private var leftPill: NSView!
    private let qualityButton = NSButton()
    private let filterButton = NSButton()
    private var captureCluster = NSView()
    private let galleryButton = NSButton()
    private let timerButton = NSButton()
    private let captureButton = NSButton()
    private var captureRingLayer: CAShapeLayer?

    private let flashView = PassthroughView()
    private let countdownLabel = PassthroughLabel(labelWithString: "")
    private var toastContainer: NSView!
    private let toastLabel = PassthroughLabel(labelWithString: "")

    private var trackingArea: NSTrackingArea?
    private var toastTimer: Timer?
    private var hideFadeTimer: Timer?

    init(frame: NSRect, device: MTLDevice, isBigWindow: Bool) {
        self.isBigWindow = isBigWindow
        self.previewView = MetalPreviewView(frame: NSRect(origin: .zero, size: frame.size), device: device)
        super.init(frame: frame)
        wantsLayer = true
        setupViews()
        syncFromSettings()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 && AppSettings.shared.popupMode == .capture { // Space snaps in Capture mode
            delegate?.canvasDidRequestCapture(self)
        } else {
            super.keyDown(with: event)
        }
    }

    private func setupViews() {
        previewView.frame = bounds
        previewView.autoresizingMask = [.width, .height]
        addSubview(previewView)

        flashView.frame = bounds
        flashView.autoresizingMask = [.width, .height]
        flashView.wantsLayer = true
        flashView.layer?.backgroundColor = NSColor.white.cgColor
        flashView.alphaValue = 0
        flashView.isHidden = true
        addSubview(flashView)

        let controlsHost: NSView
        if #available(macOS 26.0, *) {
            let glassHost = NSGlassEffectContainerView(frame: bounds)
            glassHost.autoresizingMask = [.width, .height]
            glassHost.spacing = 8
            controlsRoot.frame = bounds
            controlsRoot.autoresizingMask = [.width, .height]
            glassHost.contentView = controlsRoot
            controlsHost = glassHost
        } else {
            controlsRoot.frame = bounds
            controlsRoot.autoresizingMask = [.width, .height]
            controlsHost = controlsRoot
        }
        controlsRoot.wantsLayer = true
        addSubview(controlsHost)

        setupTopModeToggle()
        setupLeftCapturePill()
        setupCaptureCluster()
        setupOverlays()
    }

    private func makeGlassView(cornerRadius: CGFloat, interactive: Bool, content: NSView) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = interactive
            }
            glass.contentView = content
            glass.translatesAutoresizingMaskIntoConstraints = false
            return glass
        } else {
            let vfx = NSVisualEffectView()
            vfx.material = .hudWindow
            vfx.blendingMode = .withinWindow
            vfx.state = .active
            vfx.wantsLayer = true
            vfx.layer?.cornerRadius = cornerRadius
            vfx.layer?.masksToBounds = true
            vfx.layer?.borderWidth = 0.5
            vfx.layer?.borderColor = NSColor.separatorColor.cgColor
            content.translatesAutoresizingMaskIntoConstraints = false
            vfx.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: vfx.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: vfx.trailingAnchor),
                content.topAnchor.constraint(equalTo: vfx.topAnchor),
                content.bottomAnchor.constraint(equalTo: vfx.bottomAnchor)
            ])
            vfx.translatesAutoresizingMaskIntoConstraints = false
            return vfx
        }
    }

    private func setupTopModeToggle() {
        // Small icon-only Liquid Glass segmented toggle in top-right corner
        let modeInner = NSView()
        modeInner.translatesAutoresizingMaskIntoConstraints = false

        configureIconModeButton(mirrorModeButton, symbol: "person.crop.rectangle", tip: "Mirror Mode", action: #selector(onSelectMirror))
        configureIconModeButton(captureModeButton, symbol: "camera.fill", tip: "Capture Mode", action: #selector(onSelectCapture))

        modeInner.addSubview(mirrorModeButton)
        modeInner.addSubview(captureModeButton)

        NSLayoutConstraint.activate([
            mirrorModeButton.leadingAnchor.constraint(equalTo: modeInner.leadingAnchor, constant: 3),
            mirrorModeButton.topAnchor.constraint(equalTo: modeInner.topAnchor, constant: 3),
            mirrorModeButton.bottomAnchor.constraint(equalTo: modeInner.bottomAnchor, constant: -3),
            mirrorModeButton.widthAnchor.constraint(equalToConstant: 26),

            captureModeButton.leadingAnchor.constraint(equalTo: mirrorModeButton.trailingAnchor, constant: 2),
            captureModeButton.trailingAnchor.constraint(equalTo: modeInner.trailingAnchor, constant: -3),
            captureModeButton.topAnchor.constraint(equalTo: modeInner.topAnchor, constant: 3),
            captureModeButton.bottomAnchor.constraint(equalTo: modeInner.bottomAnchor, constant: -3),
            captureModeButton.widthAnchor.constraint(equalToConstant: 26)
        ])

        let modeGlass = makeGlassView(cornerRadius: 13, interactive: true, content: modeInner)
        controlsRoot.addSubview(modeGlass)

        NSLayoutConstraint.activate([
            modeGlass.trailingAnchor.constraint(equalTo: controlsRoot.trailingAnchor, constant: -10),
            modeGlass.topAnchor.constraint(equalTo: controlsRoot.topAnchor, constant: isBigWindow ? 14 : 10),
            modeGlass.heightAnchor.constraint(equalToConstant: 26)
        ])
    }

    private func configureIconModeButton(_ btn: NSButton, symbol: String, tip: String, action: Selector) {
        btn.setButtonType(.momentaryChange)
        btn.isBordered = false
        btn.wantsLayer = true
        btn.layer?.cornerRadius = 10
        btn.title = ""
        btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        btn.contentTintColor = .labelColor
        btn.toolTip = tip
        btn.target = self
        btn.action = action
        btn.translatesAutoresizingMaskIntoConstraints = false
    }

    private func setupLeftCapturePill() {
        let pillInner = NSView()
        pillInner.translatesAutoresizingMaskIntoConstraints = false

        qualityButton.setButtonType(.momentaryChange)
        qualityButton.isBordered = false
        qualityButton.contentTintColor = .labelColor
        qualityButton.font = .monospacedSystemFont(ofSize: 11, weight: .bold)
        qualityButton.target = self
        qualityButton.action = #selector(onQualityTap)
        qualityButton.toolTip = "Select Quality: Normal / Raw / 4K"
        qualityButton.translatesAutoresizingMaskIntoConstraints = false

        let sep = NSView()
        sep.wantsLayer = true
        sep.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.22).cgColor
        sep.translatesAutoresizingMaskIntoConstraints = false

        filterButton.setButtonType(.momentaryChange)
        filterButton.isBordered = false
        filterButton.contentTintColor = .labelColor
        filterButton.font = .systemFont(ofSize: 11.5, weight: .medium)
        filterButton.target = self
        filterButton.action = #selector(onFilterTap)
        filterButton.toolTip = "Choose Filter"
        filterButton.translatesAutoresizingMaskIntoConstraints = false

        pillInner.addSubview(qualityButton)
        pillInner.addSubview(sep)
        pillInner.addSubview(filterButton)

        NSLayoutConstraint.activate([
            qualityButton.leadingAnchor.constraint(equalTo: pillInner.leadingAnchor, constant: 11),
            qualityButton.topAnchor.constraint(equalTo: pillInner.topAnchor),
            qualityButton.bottomAnchor.constraint(equalTo: pillInner.bottomAnchor),

            sep.leadingAnchor.constraint(equalTo: qualityButton.trailingAnchor, constant: 8),
            sep.centerYAnchor.constraint(equalTo: pillInner.centerYAnchor),
            sep.widthAnchor.constraint(equalToConstant: 1),
            sep.heightAnchor.constraint(equalToConstant: 13),

            filterButton.leadingAnchor.constraint(equalTo: sep.trailingAnchor, constant: 8),
            filterButton.trailingAnchor.constraint(equalTo: pillInner.trailingAnchor, constant: -11),
            filterButton.topAnchor.constraint(equalTo: pillInner.topAnchor),
            filterButton.bottomAnchor.constraint(equalTo: pillInner.bottomAnchor)
        ])

        leftPill = makeGlassView(cornerRadius: 14, interactive: true, content: pillInner)
        controlsRoot.addSubview(leftPill)

        NSLayoutConstraint.activate([
            leftPill.leadingAnchor.constraint(equalTo: controlsRoot.leadingAnchor, constant: 12),
            leftPill.bottomAnchor.constraint(equalTo: controlsRoot.bottomAnchor, constant: -12),
            leftPill.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    private func setupCaptureCluster() {
        captureCluster.translatesAutoresizingMaskIntoConstraints = false
        controlsRoot.addSubview(captureCluster)

        let capSize: CGFloat = isBigWindow ? 44 : 36
        let capInner = NSView()
        capInner.translatesAutoresizingMaskIntoConstraints = false

        captureButton.setButtonType(.momentaryChange)
        captureButton.isBordered = false
        captureButton.wantsLayer = true
        captureButton.title = ""
        captureButton.target = self
        captureButton.action = #selector(onCaptureTap)
        captureButton.toolTip = "Capture Polaroid Card (Space / ⌘S)"
        captureButton.translatesAutoresizingMaskIntoConstraints = false
        if let camImg = NSImage(systemSymbolName: "camera.fill", accessibilityDescription: "Capture")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: isBigWindow ? 16 : 13, weight: .semibold)) {
            captureButton.image = camImg
            captureButton.contentTintColor = .labelColor
        }

        let ring = CAShapeLayer()
        let inset: CGFloat = 3
        ring.path = CGPath(ellipseIn: CGRect(x: inset, y: inset, width: capSize - inset * 2, height: capSize - inset * 2), transform: nil)
        ring.fillColor = NSColor.clear.cgColor
        ring.strokeColor = NSColor.labelColor.withAlphaComponent(0.32).cgColor
        ring.lineWidth = 1.5
        capInner.wantsLayer = true
        capInner.layer?.addSublayer(ring)
        self.captureRingLayer = ring

        capInner.addSubview(captureButton)
        NSLayoutConstraint.activate([
            captureButton.leadingAnchor.constraint(equalTo: capInner.leadingAnchor),
            captureButton.trailingAnchor.constraint(equalTo: capInner.trailingAnchor),
            captureButton.topAnchor.constraint(equalTo: capInner.topAnchor),
            captureButton.bottomAnchor.constraint(equalTo: capInner.bottomAnchor)
        ])
        let capGlass = makeGlassView(cornerRadius: capSize * 0.5, interactive: true, content: capInner)

        let timerInner = NSView()
        timerInner.translatesAutoresizingMaskIntoConstraints = false
        timerButton.setButtonType(.momentaryChange)
        timerButton.isBordered = false
        timerButton.title = "3s"
        timerButton.font = .monospacedSystemFont(ofSize: 11, weight: .bold)
        timerButton.contentTintColor = .labelColor
        timerButton.target = self
        timerButton.action = #selector(onTimerTap)
        timerButton.toolTip = "3-Second Self-Timer (⌘T)"
        timerButton.translatesAutoresizingMaskIntoConstraints = false
        timerInner.addSubview(timerButton)
        NSLayoutConstraint.activate([
            timerButton.leadingAnchor.constraint(equalTo: timerInner.leadingAnchor, constant: 10),
            timerButton.trailingAnchor.constraint(equalTo: timerInner.trailingAnchor, constant: -10),
            timerButton.topAnchor.constraint(equalTo: timerInner.topAnchor),
            timerButton.bottomAnchor.constraint(equalTo: timerInner.bottomAnchor)
        ])
        let timerGlass = makeGlassView(cornerRadius: 14, interactive: true, content: timerInner)

        let galInner = NSView()
        galInner.translatesAutoresizingMaskIntoConstraints = false
        galleryButton.setButtonType(.momentaryChange)
        galleryButton.isBordered = false
        galleryButton.contentTintColor = .labelColor
        galleryButton.image = NSImage(systemSymbolName: "photo.on.rectangle.angled", accessibilityDescription: "Gallery")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium))
        galleryButton.target = self
        galleryButton.action = #selector(onGalleryTap)
        galleryButton.toolTip = "Saved Polaroid Cards (⌘G)"
        galleryButton.translatesAutoresizingMaskIntoConstraints = false
        galInner.addSubview(galleryButton)
        NSLayoutConstraint.activate([
            galleryButton.leadingAnchor.constraint(equalTo: galInner.leadingAnchor),
            galleryButton.trailingAnchor.constraint(equalTo: galInner.trailingAnchor),
            galleryButton.topAnchor.constraint(equalTo: galInner.topAnchor),
            galleryButton.bottomAnchor.constraint(equalTo: galInner.bottomAnchor)
        ])
        let galGlass = makeGlassView(cornerRadius: 14, interactive: true, content: galInner)

        captureCluster.addSubview(galGlass)
        captureCluster.addSubview(timerGlass)
        captureCluster.addSubview(capGlass)

        NSLayoutConstraint.activate([
            captureCluster.trailingAnchor.constraint(equalTo: controlsRoot.trailingAnchor, constant: -12),
            captureCluster.bottomAnchor.constraint(equalTo: controlsRoot.bottomAnchor, constant: -12),
            captureCluster.heightAnchor.constraint(equalToConstant: capSize),

            capGlass.trailingAnchor.constraint(equalTo: captureCluster.trailingAnchor),
            capGlass.centerYAnchor.constraint(equalTo: captureCluster.centerYAnchor),
            capGlass.widthAnchor.constraint(equalToConstant: capSize),
            capGlass.heightAnchor.constraint(equalToConstant: capSize),

            timerGlass.trailingAnchor.constraint(equalTo: capGlass.leadingAnchor, constant: -8),
            timerGlass.centerYAnchor.constraint(equalTo: captureCluster.centerYAnchor),
            timerGlass.heightAnchor.constraint(equalToConstant: 28),

            galGlass.trailingAnchor.constraint(equalTo: timerGlass.leadingAnchor, constant: -6),
            galGlass.leadingAnchor.constraint(equalTo: captureCluster.leadingAnchor),
            galGlass.centerYAnchor.constraint(equalTo: captureCluster.centerYAnchor),
            galGlass.widthAnchor.constraint(equalToConstant: 28),
            galGlass.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    private func setupOverlays() {
        countdownLabel.font = .systemFont(ofSize: isBigWindow ? 76 : 52, weight: .bold)
        countdownLabel.textColor = .white
        countdownLabel.alignment = .center
        countdownLabel.isHidden = true
        countdownLabel.wantsLayer = true
        countdownLabel.layer?.shadowColor = NSColor.black.cgColor
        countdownLabel.layer?.shadowOpacity = 0.6
        countdownLabel.layer?.shadowRadius = 8
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countdownLabel)

        let toastInner = PassthroughView()
        toastInner.translatesAutoresizingMaskIntoConstraints = false
        toastLabel.font = .systemFont(ofSize: 11.5, weight: .semibold)
        toastLabel.textColor = .labelColor
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastInner.addSubview(toastLabel)

        NSLayoutConstraint.activate([
            toastLabel.leadingAnchor.constraint(equalTo: toastInner.leadingAnchor, constant: 12),
            toastLabel.trailingAnchor.constraint(equalTo: toastInner.trailingAnchor, constant: -12),
            toastLabel.centerYAnchor.constraint(equalTo: toastInner.centerYAnchor)
        ])

        toastContainer = makeGlassView(cornerRadius: 14, interactive: false, content: toastInner)
        toastContainer.alphaValue = 0
        toastContainer.isHidden = true
        addSubview(toastContainer)

        NSLayoutConstraint.activate([
            countdownLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            countdownLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            toastContainer.centerXAnchor.constraint(equalTo: centerXAnchor),
            toastContainer.topAnchor.constraint(equalTo: topAnchor, constant: isBigWindow ? 14 : 10),
            toastContainer.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.captureRingLayer?.strokeColor = NSColor.labelColor.withAlphaComponent(0.32).cgColor
            self.updateModePillAppearance()
        }
    }

    private func updateModePillAppearance() {
        let isCapture = AppSettings.shared.popupMode == .capture
        let activeBG = NSColor.labelColor.withAlphaComponent(0.16).cgColor
        mirrorModeButton.layer?.backgroundColor = isCapture ? NSColor.clear.cgColor : activeBG
        captureModeButton.layer?.backgroundColor = isCapture ? activeBG : NSColor.clear.cgColor
        mirrorModeButton.contentTintColor = isCapture ? .secondaryLabelColor : .labelColor
        captureModeButton.contentTintColor = isCapture ? .labelColor : .secondaryLabelColor
    }

    func syncFromSettings() {
        let s = AppSettings.shared
        let isCapture = (s.popupMode == .capture)

        effectiveAppearance.performAsCurrentDrawingAppearance {
            self.updateModePillAppearance()
        }

        qualityButton.title = s.qualityMode.badge
        filterButton.title = s.colorFilter.badge
        leftPill.isHidden = !isCapture
        captureCluster.isHidden = !isCapture

        controlsRoot.isHidden = s.hideControls
        controlsRoot.alphaValue = s.hideControls ? 0 : 1
    }

    func triggerShutterFlash() {
        flashView.isHidden = false
        flashView.alphaValue = 0.65
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            flashView.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            self?.flashView.isHidden = true
        })
    }

    func setCountdown(_ value: Int?) {
        if let value {
            countdownLabel.stringValue = "\(value)"
            countdownLabel.isHidden = false
        } else {
            countdownLabel.isHidden = true
        }
    }

    func showToast(_ message: String) {
        toastTimer?.invalidate()
        toastLabel.stringValue = message
        toastContainer.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            toastContainer.animator().alphaValue = 1
        }
        toastTimer = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: false) { [weak self] _ in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.25
                self?.toastContainer.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                self?.toastContainer.isHidden = true
            })
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        revealControlsTemporarily()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        revealControlsTemporarily()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if isBigWindow && !AppSettings.shared.hideControls {
            hideFadeTimer?.invalidate()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                controlsRoot.animator().alphaValue = 0.2
            }
        }
    }

    private func revealControlsTemporarily() {
        guard !AppSettings.shared.hideControls else { return }
        if controlsRoot.alphaValue < 0.99 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                controlsRoot.animator().alphaValue = 1
            }
        }
        if isBigWindow {
            hideFadeTimer?.invalidate()
            hideFadeTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
                guard let self else { return }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.35
                    self.controlsRoot.animator().alphaValue = 0.2
                }
            }
        }
    }

    @objc private func onSelectMirror() { delegate?.canvas(self, didSelectMode: .mirror) }
    @objc private func onSelectCapture() { delegate?.canvas(self, didSelectMode: .capture) }
    @objc private func onCaptureTap() { delegate?.canvasDidRequestCapture(self) }
    @objc private func onTimerTap() { delegate?.canvasDidRequestTimerCapture(self) }
    @objc private func onGalleryTap() { delegate?.canvasDidRequestGallery(self) }

    @objc private func onQualityTap() {
        guard let menu = delegate?.canvasBuildQualityMenu() else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: qualityButton.bounds.height + 6), in: qualityButton)
    }

    @objc private func onFilterTap() {
        guard let menu = delegate?.canvasBuildFilterMenu() else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: filterButton.bounds.height + 6), in: filterButton)
    }
}
