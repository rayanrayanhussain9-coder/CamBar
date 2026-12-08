import Cocoa

protocol GalleryWindowDelegate: AnyObject {
    func gallery(_ controller: GalleryWindowController, didSelect item: PhotoItem)
    func galleryWindowDidClose(_ controller: GalleryWindowController)
}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class GalleryThumbCard: NSView {
    private let item: PhotoItem
    private let onClick: (PhotoItem) -> Void
    private var tracking: NSTrackingArea?

    init(item: PhotoItem, onClick: @escaping (PhotoItem) -> Void) {
        self.item = item
        self.onClick = onClick
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 151))
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor(white: 0.14, alpha: 1.0).cgColor
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor

        let imgView = NSImageView()
        imgView.imageScaling = .scaleProportionallyUpOrDown
        imgView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imgView)

        NSLayoutConstraint.activate([
            imgView.topAnchor.constraint(equalTo: topAnchor),
            imgView.bottomAnchor.constraint(equalTo: bottomAnchor),
            imgView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imgView.trailingAnchor.constraint(equalTo: trailingAnchor),
            widthAnchor.constraint(equalToConstant: 200),
            heightAnchor.constraint(equalToConstant: 151)
        ])

        DispatchQueue.global(qos: .userInitiated).async {
            guard let img = NSImage(contentsOf: item.url) else { return }
            DispatchQueue.main.async {
                imgView.image = img
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            onClick(item)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.borderWidth = 2
    }

    override func mouseExited(with event: NSEvent) {
        layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.16).cgColor
        layer?.borderWidth = 1
    }
}

final class GalleryWindowController: NSObject, NSWindowDelegate {
    weak var delegate: GalleryWindowDelegate?
    private(set) var window: NSWindow!
    private let scrollView = NSScrollView()
    private let gridContainer = NSStackView()
    private let countLabel = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "No saved cards yet.\nSwitch to Capture Mode and snap a photo!")
    private var currentCols = 3

    override init() {
        super.init()
        setupWindow()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reload),
            name: PhotoStore.didChangeNotification,
            object: nil
        )
    }

    var isVisible: Bool { window.isVisible }

    private func setupWindow() {
        let size = NSSize(width: 680, height: 460)
        window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "CamBar Album"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 480, height: 320)
        window.delegate = self

        let root = NSView(frame: NSRect(origin: .zero, size: size))
        let host: NSView
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(frame: root.bounds)
            g.style = .regular
            g.contentView = root
            host = g
        } else {
            let v = NSVisualEffectView(frame: root.bounds)
            v.material = .hudWindow
            v.state = .active
            v.addSubview(root)
            host = v
        }
        window.contentView = host

        countLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        countLabel.textColor = .secondaryLabelColor
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(countLabel)

        let openFolderBtn = NSButton(title: "Open Folder", target: self, action: #selector(openFolder))
        openFolderBtn.bezelStyle = .rounded
        openFolderBtn.controlSize = .small
        openFolderBtn.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(openFolderBtn)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(scrollView)

        gridContainer.orientation = .vertical
        gridContainer.alignment = .leading
        gridContainer.spacing = 16
        gridContainer.edgeInsets = NSEdgeInsets(top: 10, left: 24, bottom: 24, right: 24)
        gridContainer.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedDocumentView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(gridContainer)
        scrollView.documentView = docView

        NSLayoutConstraint.activate([
            countLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            countLabel.trailingAnchor.constraint(equalTo: openFolderBtn.leadingAnchor, constant: -10),

            openFolderBtn.centerYAnchor.constraint(equalTo: countLabel.centerYAnchor),
            openFolderBtn.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),

            scrollView.topAnchor.constraint(equalTo: root.topAnchor, constant: 42),
            scrollView.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: root.bottomAnchor),

            docView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            docView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            docView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),

            gridContainer.topAnchor.constraint(equalTo: docView.topAnchor),
            gridContainer.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            gridContainer.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            gridContainer.bottomAnchor.constraint(equalTo: docView.bottomAnchor)
        ])

        emptyLabel.alignment = .center
        emptyLabel.font = .systemFont(ofSize: 14, weight: .medium)
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])

        window.center()
    }

    @objc private func openFolder() {
        let dir = CameraPipeline.photosDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    func show() {
        reload()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func reload() {
        let items = PhotoStore.shared.listPhotos()
        gridContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        emptyLabel.isHidden = !items.isEmpty
        countLabel.stringValue = items.count == 1 ? "1 card" : "\(items.count) cards"

        let cols = computedColumns()
        currentCols = cols
        var idx = 0
        while idx < items.count {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 16
            row.alignment = .centerY
            for _ in 0..<cols where idx < items.count {
                let item = items[idx]
                let card = GalleryThumbCard(item: item) { [weak self] clicked in
                    guard let self else { return }
                    self.delegate?.gallery(self, didSelect: clicked)
                }
                row.addArrangedSubview(card)
                idx += 1
            }
            gridContainer.addArrangedSubview(row)
        }
    }

    private func computedColumns() -> Int {
        let w = window.contentView?.bounds.width ?? 680
        return max(2, Int((w - 32) / 216))
    }

    func windowDidResize(_ notification: Notification) {
        let cols = computedColumns()
        if cols != currentCols {
            reload()
        }
    }

    func windowWillClose(_ notification: Notification) {
        delegate?.galleryWindowDidClose(self)
    }
}
