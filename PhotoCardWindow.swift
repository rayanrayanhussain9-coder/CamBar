import Cocoa

final class PolaroidCardView: NSView, NSTextFieldDelegate {
    private let photoBox = NSView()
    private let imageView = NSImageView()
    let captionField = NSTextField()
    private let dateLabel = NSTextField(labelWithString: "")

    var currentItem: PhotoItem?
    var onCaptionChanged: (() -> Void)?

    private let cardW: CGFloat = 540
    private let margin: CGFloat = 20
    private var photoW: CGFloat { cardW - margin * 2 } // 500
    private var photoH: CGFloat { round(photoW * 9.0 / 16.0) } // 281 (exact 16:9)
    private let chinH: CGFloat = 108

    var cardSize: NSSize {
        NSSize(width: cardW, height: margin + photoH + chinH) // 540 x 409
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: NSRect(origin: .zero, size: NSSize(width: 540, height: 409)))
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func setup() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(red: 0.980, green: 0.973, blue: 0.955, alpha: 1.0).cgColor
        layer?.cornerRadius = 4
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(red: 0.88, green: 0.86, blue: 0.82, alpha: 1.0).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 18
        layer?.shadowOffset = CGSize(width: 0, height: -6)

        photoBox.wantsLayer = true
        photoBox.layer?.backgroundColor = NSColor(white: 0.08, alpha: 1.0).cgColor
        photoBox.layer?.borderWidth = 0.5
        photoBox.layer?.borderColor = NSColor.black.withAlphaComponent(0.14).cgColor
        photoBox.translatesAutoresizingMaskIntoConstraints = false
        addSubview(photoBox)

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false
        photoBox.addSubview(imageView)

        captionField.isBordered = false
        captionField.isBezeled = false
        captionField.drawsBackground = false
        captionField.focusRingType = .none
        captionField.alignment = .center
        captionField.textColor = NSColor(red: 0.16, green: 0.15, blue: 0.14, alpha: 1.0)
        captionField.font = NSFont(name: "SnellRoundhand", size: 30) ?? NSFont.systemFont(ofSize: 24, weight: .medium)
        captionField.placeholderAttributedString = NSAttributedString(
            string: "Write a moment...",
            attributes: [
                .font: NSFont(name: "SnellRoundhand", size: 28) ?? NSFont.systemFont(ofSize: 22),
                .foregroundColor: NSColor(red: 0.62, green: 0.60, blue: 0.56, alpha: 0.75)
            ]
        )
        captionField.delegate = self
        captionField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(captionField)

        dateLabel.alignment = .center
        dateLabel.textColor = NSColor(red: 0.30, green: 0.28, blue: 0.26, alpha: 1.0)
        dateLabel.font = NSFont(name: "AmericanTypewriter", size: 13.5)
            ?? NSFont(name: "CourierNewPSMT", size: 13.5)
            ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(dateLabel)

        NSLayoutConstraint.activate([
            photoBox.topAnchor.constraint(equalTo: topAnchor, constant: margin),
            photoBox.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin),
            photoBox.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
            photoBox.heightAnchor.constraint(equalToConstant: photoH),

            imageView.topAnchor.constraint(equalTo: photoBox.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: photoBox.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: photoBox.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: photoBox.bottomAnchor),

            captionField.topAnchor.constraint(equalTo: photoBox.bottomAnchor, constant: 18),
            captionField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            captionField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),

            dateLabel.topAnchor.constraint(equalTo: captionField.bottomAnchor, constant: 8),
            dateLabel.centerXAnchor.constraint(equalTo: centerXAnchor)
        ])
    }

    func display(item: PhotoItem, preloadedImage: NSImage? = nil) {
        currentItem = item
        if let preloadedImage {
            imageView.image = preloadedImage
        } else if let loaded = NSImage(contentsOf: item.url) {
            imageView.image = extractInnerPhotoIfNeeded(from: loaded)
        } else {
            imageView.image = nil
        }
        captionField.stringValue = PhotoStore.shared.caption(for: item.url)
        dateLabel.stringValue = item.formattedCardDate
    }

    private func extractInnerPhotoIfNeeded(from img: NSImage) -> NSImage {
        // Crop via CGImage in raw pixel coordinates (top-left origin) to avoid Retina DPI point mismatches.
        var proposed = NSRect(origin: .zero, size: img.size)
        guard let cg = img.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            return img
        }
        let pw = CGFloat(cg.width)
        let ph = CGFloat(cg.height)
        let totalCardH = margin + photoH + chinH // 409
        guard pw > 0, ph > 0 else { return img }

        let ratio = pw / ph
        let cardRatio = cardW / totalCardH // ~1.3203
        guard abs(ratio - cardRatio) < 0.03 else {
            return img
        }

        let sx = pw / cardW
        let sy = ph / totalCardH
        let cropRect = CGRect(x: margin * sx, y: margin * sy, width: photoW * sx, height: photoH * sy).integral
        guard let croppedCG = cg.cropping(to: cropRect) else {
            return img
        }
        return NSImage(cgImage: croppedCG, size: NSSize(width: photoW, height: photoH))
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let item = currentItem else { return }
        PhotoStore.shared.setCaption(captionField.stringValue, for: item.url)
        onCaptionChanged?()
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard let item = currentItem else { return }
        PhotoStore.shared.setCaption(captionField.stringValue, for: item.url)
        onCaptionChanged?()
    }

    func renderCardImage() -> NSImage? {
        layoutSubtreeIfNeeded()

        let scale: CGFloat = 2.0
        let pxW = Int(bounds.width * scale)
        let pxH = Int(bounds.height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = bounds.size

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            NSColor(red: 0.980, green: 0.973, blue: 0.955, alpha: 1.0).setFill()
            bounds.fill()

            NSColor(red: 0.88, green: 0.86, blue: 0.82, alpha: 1.0).setStroke()
            let borderPath = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
            borderPath.lineWidth = 1
            borderPath.stroke()

            let photoRect = NSRect(x: margin, y: chinH, width: photoW, height: photoH)
            if let img = imageView.image {
                img.draw(in: photoRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }
            NSColor.black.withAlphaComponent(0.14).setStroke()
            NSBezierPath(rect: photoRect).stroke()

            let captionText = captionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !captionText.isEmpty {
                let pStyle = NSMutableParagraphStyle()
                pStyle.alignment = .center
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: captionField.font ?? NSFont.systemFont(ofSize: 26),
                    .foregroundColor: captionField.textColor ?? NSColor.black,
                    .paragraphStyle: pStyle
                ]
                let capRect = NSRect(x: 28, y: 42, width: bounds.width - 56, height: 46)
                NSString(string: captionText).draw(in: capRect, withAttributes: attrs)
            }

            let pStyle = NSMutableParagraphStyle()
            pStyle.alignment = .center
            let dateAttrs: [NSAttributedString.Key: Any] = [
                .font: dateLabel.font ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                .foregroundColor: dateLabel.textColor ?? NSColor.darkGray,
                .paragraphStyle: pStyle
            ]
            let dateRect = NSRect(x: 28, y: 18, width: bounds.width - 56, height: 22)
            NSString(string: dateLabel.stringValue).draw(in: dateRect, withAttributes: dateAttrs)
            ctx.flushGraphics()
        }
        NSGraphicsContext.restoreGraphicsState()

        let out = NSImage(size: bounds.size)
        out.addRepresentation(rep)
        return out
    }
}

protocol PhotoCardWindowDelegate: AnyObject {
    func photoCardDidRequestGallery(_ controller: PhotoCardWindowController)
    func photoCardWindowDidClose(_ controller: PhotoCardWindowController)
}

final class PhotoCardWindowController: NSObject, NSWindowDelegate {
    weak var delegate: PhotoCardWindowDelegate?
    private(set) var window: NSWindow!
    private let cardView = PolaroidCardView()
    private let toastLabel = NSTextField(labelWithString: "")
    private var toastGlass: NSView!
    private let prevBtn = NSButton()
    private let nextBtn = NSButton()
    private var toastTimer: Timer?
    private var saveDebounceTimer: Timer?
    private var hasDirtyCaption = false

    private var items: [PhotoItem] = []
    private var currentIndex = 0

    override init() {
        super.init()
        setupWindow()
    }

    var isVisible: Bool { window.isVisible }

    private func setupWindow() {
        let winSize = NSSize(width: 604, height: 520)
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: winSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "CamBar Moment"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.isReleasedWhenClosed = false
        window.delegate = self

        let backdrop: NSView
        let contentRoot = NSView(frame: NSRect(origin: .zero, size: winSize))
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: contentRoot.bounds)
            glass.style = .regular
            glass.cornerRadius = 18
            glass.contentView = contentRoot
            backdrop = glass
        } else {
            let vfx = NSVisualEffectView(frame: contentRoot.bounds)
            vfx.material = .hudWindow
            vfx.blendingMode = .behindWindow
            vfx.state = .active
            vfx.wantsLayer = true
            vfx.layer?.cornerRadius = 18
            vfx.layer?.masksToBounds = true
            vfx.addSubview(contentRoot)
            backdrop = vfx
        }
        window.contentView = backdrop

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.onCaptionChanged = { [weak self] in
            self?.hasDirtyCaption = true
            self?.scheduleCardSave()
        }
        contentRoot.addSubview(cardView)

        let barInner = NSView()
        barInner.translatesAutoresizingMaskIntoConstraints = false

        configureActionButton(prevBtn, symbol: "chevron.left", title: "", tip: "Previous Photo", action: #selector(onPrev))
        configureActionButton(nextBtn, symbol: "chevron.right", title: "", tip: "Next Photo", action: #selector(onNext))
        let galleryBtn = NSButton()
        configureActionButton(galleryBtn, symbol: "square.grid.2x2", title: "Album", tip: "View Saved Cards", action: #selector(onGallery))
        let copyBtn = NSButton()
        configureActionButton(copyBtn, symbol: "doc.on.doc", title: "Copy Card", tip: "Copy Polaroid Card", action: #selector(onCopyCard))
        let revealBtn = NSButton()
        configureActionButton(revealBtn, symbol: "folder", title: "Reveal", tip: "Show in Finder", action: #selector(onReveal))
        let trashBtn = NSButton()
        configureActionButton(trashBtn, symbol: "trash", title: "", tip: "Move Card to Trash", action: #selector(onDelete))

        let stack = NSStackView(views: [prevBtn, nextBtn, galleryBtn, copyBtn, revealBtn, trashBtn])
        stack.orientation = .horizontal
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        barInner.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: barInner.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: barInner.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: barInner.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: barInner.bottomAnchor, constant: -6)
        ])

        let toolbarGlass: NSView
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.style = .regular
            g.cornerRadius = 17
            if #available(macOS 27.0, *) { g.effectIsInteractive = true }
            g.contentView = barInner
            g.translatesAutoresizingMaskIntoConstraints = false
            toolbarGlass = g
        } else {
            let v = NSVisualEffectView()
            v.material = .hudWindow
            v.state = .active
            v.wantsLayer = true
            v.layer?.cornerRadius = 17
            v.addSubview(barInner)
            NSLayoutConstraint.activate([
                barInner.leadingAnchor.constraint(equalTo: v.leadingAnchor),
                barInner.trailingAnchor.constraint(equalTo: v.trailingAnchor),
                barInner.topAnchor.constraint(equalTo: v.topAnchor),
                barInner.bottomAnchor.constraint(equalTo: v.bottomAnchor)
            ])
            v.translatesAutoresizingMaskIntoConstraints = false
            toolbarGlass = v
        }
        contentRoot.addSubview(toolbarGlass)

        let toastInner = NSView()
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
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.style = .regular
            g.cornerRadius = 13
            g.contentView = toastInner
            g.translatesAutoresizingMaskIntoConstraints = false
            toastGlass = g
        } else {
            let v = NSVisualEffectView()
            v.material = .hudWindow
            v.state = .active
            v.wantsLayer = true
            v.layer?.cornerRadius = 13
            v.addSubview(toastInner)
            NSLayoutConstraint.activate([
                toastInner.leadingAnchor.constraint(equalTo: v.leadingAnchor),
                toastInner.trailingAnchor.constraint(equalTo: v.trailingAnchor),
                toastInner.topAnchor.constraint(equalTo: v.topAnchor),
                toastInner.bottomAnchor.constraint(equalTo: v.bottomAnchor)
            ])
            v.translatesAutoresizingMaskIntoConstraints = false
            toastGlass = v
        }
        toastGlass.isHidden = true
        toastGlass.alphaValue = 0
        contentRoot.addSubview(toastGlass)

        let cardSize = cardView.cardSize
        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: contentRoot.centerXAnchor),
            cardView.topAnchor.constraint(equalTo: contentRoot.topAnchor, constant: 34),
            cardView.widthAnchor.constraint(equalToConstant: cardSize.width),
            cardView.heightAnchor.constraint(equalToConstant: cardSize.height),

            toolbarGlass.centerXAnchor.constraint(equalTo: contentRoot.centerXAnchor),
            toolbarGlass.topAnchor.constraint(equalTo: cardView.bottomAnchor, constant: 18),
            toolbarGlass.heightAnchor.constraint(equalToConstant: 34),

            toastGlass.centerXAnchor.constraint(equalTo: contentRoot.centerXAnchor),
            toastGlass.topAnchor.constraint(equalTo: contentRoot.topAnchor, constant: 10),
            toastGlass.heightAnchor.constraint(equalToConstant: 26)
        ])

        window.center()
    }

    private func configureActionButton(_ btn: NSButton, symbol: String, title: String, tip: String, action: Selector) {
        btn.setButtonType(.momentaryChange)
        btn.isBordered = false
        btn.contentTintColor = .labelColor
        btn.font = .systemFont(ofSize: 11.5, weight: .medium)
        btn.title = title
        btn.toolTip = tip
        btn.target = self
        btn.action = action
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)) {
            btn.image = img
            btn.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
    }

    func showNewCapture(url: URL, capturedImage: NSImage) {
        hasDirtyCaption = false
        let newItem = PhotoItem(url: url, date: Date())
        items = [newItem] + PhotoStore.shared.listPhotos().filter { $0.url != url }
        currentIndex = 0
        cardView.display(item: newItem, preloadedImage: capturedImage)
        prevBtn.isEnabled = false
        nextBtn.isEnabled = items.count > 1

        let wasVisible = window.isVisible
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.layoutIfNeeded()

        writeCurrentCardToDisk(notify: true)
        showToast("Saved: \(url.lastPathComponent)")

        if !wasVisible {
            cardView.alphaValue = 0
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                cardView.animator().alphaValue = 1
            }
        }
    }

    func showExisting(url: URL) {
        hasDirtyCaption = false
        items = PhotoStore.shared.listPhotos()
        guard let idx = items.firstIndex(where: { $0.url == url }) else { return }
        currentIndex = idx
        displayCurrent()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func displayCurrent() {
        hasDirtyCaption = false
        guard items.indices.contains(currentIndex) else { return }
        cardView.display(item: items[currentIndex])
        prevBtn.isEnabled = currentIndex > 0
        nextBtn.isEnabled = currentIndex < items.count - 1
    }

    private func scheduleCardSave() {
        saveDebounceTimer?.invalidate()
        saveDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            self?.flushDirtyCaptionSave(notify: true)
        }
    }

    private func flushDirtyCaptionSave(notify: Bool) {
        guard hasDirtyCaption else { return }
        hasDirtyCaption = false
        writeCurrentCardToDisk(notify: notify)
    }

    private func writeCurrentCardToDisk(notify: Bool) {
        guard let item = cardView.currentItem,
              let cardImage = cardView.renderCardImage(),
              let tiff = cardImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return
        }
        let ext = item.url.pathExtension.lowercased()
        let encoded: Data?
        if ext == "jpg" || ext == "jpeg" {
            encoded = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.94])
        } else {
            encoded = rep.representation(using: .png, properties: [:])
        }
        guard let data = encoded else { return }
        try? FileManager.default.createDirectory(at: item.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: item.url, options: .atomic)
        if notify {
            PhotoStore.shared.notifyPhotosChanged()
        }
    }

    @objc private func onPrev() {
        saveDebounceTimer?.invalidate()
        flushDirtyCaptionSave(notify: false)
        guard currentIndex > 0 else { return }
        currentIndex -= 1
        displayCurrent()
    }

    @objc private func onNext() {
        saveDebounceTimer?.invalidate()
        flushDirtyCaptionSave(notify: false)
        guard currentIndex < items.count - 1 else { return }
        currentIndex += 1
        displayCurrent()
    }

    @objc private func onGallery() {
        saveDebounceTimer?.invalidate()
        flushDirtyCaptionSave(notify: true)
        delegate?.photoCardDidRequestGallery(self)
    }

    @objc private func onCopyCard() {
        window.makeFirstResponder(nil)
        guard let cardImage = cardView.renderCardImage() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([cardImage])
        showToast("Polaroid Card Copied ✓")
    }

    @objc private func onReveal() {
        guard let item = cardView.currentItem else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    @objc private func onDelete() {
        saveDebounceTimer?.invalidate()
        hasDirtyCaption = false
        guard items.indices.contains(currentIndex) else { return }
        let target = items[currentIndex]
        NSWorkspace.shared.recycle([target.url]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                PhotoStore.shared.notifyPhotosChanged()
                self.items = PhotoStore.shared.listPhotos()
                if self.items.isEmpty {
                    self.window.close()
                } else {
                    self.currentIndex = min(self.currentIndex, self.items.count - 1)
                    self.displayCurrent()
                }
            }
        }
    }

    private func showToast(_ msg: String) {
        toastTimer?.invalidate()
        toastLabel.stringValue = msg
        toastGlass.isHidden = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            toastGlass.animator().alphaValue = 1
        }
        toastTimer = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: false) { [weak self] _ in
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                self?.toastGlass.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                self?.toastGlass.isHidden = true
            })
        }
    }

    func windowWillClose(_ notification: Notification) {
        saveDebounceTimer?.invalidate()
        flushDirtyCaptionSave(notify: true)
        delegate?.photoCardWindowDidClose(self)
    }
}
