import Cocoa
import AVFoundation

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate, CameraCanvasDelegate, PhotoCardWindowDelegate, GalleryWindowDelegate {
    private let pipeline = CameraPipeline()
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let popupSize = NSSize(width: 480, height: 270)

    private var popoverCanvas: CameraCanvasView!
    private var bigWindow: NSWindow?
    private var bigCanvas: CameraCanvasView?

    private lazy var cardController: PhotoCardWindowController = {
        let c = PhotoCardWindowController()
        c.delegate = self
        return c
    }()

    private lazy var galleryController: GalleryWindowController = {
        let g = GalleryWindowController()
        g.delegate = self
        return g
    }()

    private var countdownTimer: Timer?
    private var countdownRemaining = 0
    private var lastCapturedImage: NSImage?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?

    private let shutterSound: NSSound? = {
        let systemShutter = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Shutter.aif"
        return NSSound(contentsOfFile: systemShutter, byReference: true) ?? NSSound(named: "Tink")
    }()
    private let tickSound: NSSound? = NSSound(named: "Tink")

    private var mirrorModeMenuItem: NSMenuItem?
    private var captureModeMenuItem: NSMenuItem?
    private var toggleWindowMenuItem: NSMenuItem?
    private var alwaysOnTopMenuItem: NSMenuItem?
    private var hideControlsMenuItem: NSMenuItem?
    private var keepInDockMenuItem: NSMenuItem?
    private var launchAtLoginMenuItem: NSMenuItem?
    private var qualityItems: [QualityMode: NSMenuItem] = [:]
    private var colorItems: [ColorFilter: NSMenuItem] = [:]

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusItem()
        setupPopover()
        buildMainMenu()

        pipeline.onFrameReady = { [weak self] texture in
            guard let self else { return }
            if self.popover.isShown {
                self.popoverCanvas.previewView.displayTexture(texture)
            }
            if let win = self.bigWindow, win.isVisible {
                self.bigCanvas?.previewView.displayTexture(texture)
            }
        }
        pipeline.onPermissionDenied = { [weak self] in
            self?.showCameraPermissionAlert()
        }

        LaunchAtLogin.sync(enabled: AppSettings.shared.launchAtLogin)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsChange),
            name: AppSettings.didChangeNotification,
            object: nil
        )
        handleSettingsChange()

        if AppSettings.shared.keepInDock {
            NSApp.setActivationPolicy(.regular)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && !popover.isShown {
            togglePopover(nil)
        }
        return true
    }

    // MARK: - Status Bar & Popover

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let icon = NSImage(systemSymbolName: "camera.aperture", accessibilityDescription: "CamBar")?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .medium))
            icon?.isTemplate = true
            button.image = icon
            button.target = self
            button.action = #selector(statusBarClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    private func setupPopover() {
        popoverCanvas = CameraCanvasView(frame: NSRect(origin: .zero, size: popupSize), device: pipeline.device, isBigWindow: false)
        popoverCanvas.delegate = self

        let controller = NSViewController()
        controller.view = popoverCanvas

        popover.contentViewController = controller
        popover.contentSize = popupSize
        popover.behavior = .applicationDefined
        popover.delegate = self
    }

    @objc private func statusBarClicked(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            let menu = buildContextMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: button)
            return
        }
        togglePopover(sender)
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
            installPopoverMonitors()
            updateCameraRunningState()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        removePopoverMonitors()
        cancelCountdown()
        popoverCanvas.previewView.clearFrame()
        updateCameraRunningState()
    }

    private func installPopoverMonitors() {
        removePopoverMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.handleGlobalClickOutsidePopover()
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, let self, self.popover.isShown {
                self.popover.performClose(nil)
                return nil
            }
            return event
        }
    }

    private func removePopoverMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
    }

    private func handleGlobalClickOutsidePopover() {
        guard popover.isShown else { return }
        let mouse = NSEvent.mouseLocation
        if let popWin = popover.contentViewController?.view.window, popWin.frame.contains(mouse) {
            return
        }
        // Keep popover open when interacting with the menu bar (including macOS green camera indicator)
        // or Control Center Video Effects panels.
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
           mouse.y >= screen.frame.maxY - 44 {
            return
        }
        if let primaryH = NSScreen.screens.first?.frame.height,
           let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            let cgPoint = CGPoint(x: mouse.x, y: primaryH - mouse.y)
            for info in list {
                guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: boundsDict),
                      rect.contains(cgPoint) else { continue }
                let owner = info[kCGWindowOwnerName as String] as? String ?? ""
                if owner == "Dock" && rect.height > 150 { continue }
                if owner == "CamBar" || owner == "Control Center" || owner == "ControlCenter" || owner == "SystemUIServer" || owner == "Window Server" {
                    return
                }
                break
            }
        }
        popover.performClose(nil)
    }

    // MARK: - Big Window

    @objc private func toggleBigWindow(_ sender: Any?) {
        if let win = bigWindow, win.isVisible {
            win.close()
        } else {
            showBigWindow()
        }
    }

    private func showBigWindow() {
        if popover.isShown {
            popover.performClose(nil)
        }

        if bigWindow == nil {
            let initialSize = NSSize(width: 960, height: 540)
            let win = NSWindow(
                contentRect: NSRect(origin: .zero, size: initialSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "CamBar"
            win.titleVisibility = .hidden
            win.titlebarAppearsTransparent = true
            win.isMovableByWindowBackground = true
            win.backgroundColor = NSColor(white: 0.06, alpha: 1.0)
            win.contentAspectRatio = NSSize(width: 16, height: 9)
            win.minSize = NSSize(width: 480, height: 270)
            win.collectionBehavior = [.fullScreenPrimary]
            win.isReleasedWhenClosed = false
            win.delegate = self

            let canvas = CameraCanvasView(frame: NSRect(origin: .zero, size: initialSize), device: pipeline.device, isBigWindow: true)
            canvas.delegate = self
            win.contentView = canvas
            win.center()

            self.bigCanvas = canvas
            self.bigWindow = win
        }

        NSApp.setActivationPolicy(.regular)
        applyWindowLevel()
        bigWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let canvas = bigCanvas {
            bigWindow?.makeFirstResponder(canvas)
        }
        updateCameraRunningState()
        syncMenuStates()
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) == bigWindow else { return }
        cancelCountdown()
        DispatchQueue.main.async { [weak self] in
            self?.updateCameraRunningState()
            self?.syncActivationPolicy()
            self?.syncMenuStates()
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        bigWindow?.resizeIncrements = NSSize(width: 1, height: 1)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        bigWindow?.contentAspectRatio = NSSize(width: 16, height: 9)
    }

    private func applyWindowLevel() {
        bigWindow?.level = AppSettings.shared.alwaysOnTop ? .floating : .normal
    }

    private func updateCameraRunningState() {
        let shouldRun = popover.isShown || (bigWindow?.isVisible == true)
        if shouldRun {
            pipeline.start()
        } else {
            pipeline.stop()
        }
    }

    private func syncActivationPolicy() {
        let anyWindowOpen = (bigWindow?.isVisible == true) || cardController.isVisible || galleryController.isVisible
        if anyWindowOpen || AppSettings.shared.keepInDock {
            NSApp.setActivationPolicy(.regular)
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    // MARK: - Top-Left Application Menu Bar (NSApp.mainMenu)

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // 1. CamBar App Menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About CamBar", action: #selector(showAbout(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Open Saved Cards…", action: #selector(openPhotosFolder(_:)), keyEquivalent: "o")
        appMenu.addItem(withTitle: "System Video Effects…", action: #selector(openVideoEffects(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let dockItem = NSMenuItem(title: "Keep in Dock When Closed", action: #selector(toggleKeepInDock(_:)), keyEquivalent: "")
        self.keepInDockMenuItem = dockItem
        appMenu.addItem(dockItem)
        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        self.launchAtLoginMenuItem = loginItem
        appMenu.addItem(loginItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit CamBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // 2. Capture Menu
        let capItem = NSMenuItem()
        let capMenu = NSMenu(title: "Capture")
        let mirItem = NSMenuItem(title: "Mirror Mode", action: #selector(selectMirrorMode(_:)), keyEquivalent: "")
        self.mirrorModeMenuItem = mirItem
        capMenu.addItem(mirItem)
        let capModeItem = NSMenuItem(title: "Capture Mode", action: #selector(selectCaptureMode(_:)), keyEquivalent: "")
        self.captureModeMenuItem = capModeItem
        capMenu.addItem(capModeItem)
        capMenu.addItem(.separator())
        capMenu.addItem(withTitle: "Take Photo Card", action: #selector(captureNow(_:)), keyEquivalent: "s")
        capMenu.addItem(withTitle: "3-Second Self-Timer", action: #selector(captureWithTimer(_:)), keyEquivalent: "t")
        capMenu.addItem(.separator())
        capMenu.addItem(withTitle: "Open Moments Gallery", action: #selector(openGallery(_:)), keyEquivalent: "g")
        capMenu.addItem(withTitle: "Open Latest Photo Card", action: #selector(openLatestCard(_:)), keyEquivalent: "l")
        capMenu.addItem(withTitle: "Copy Last Photo", action: #selector(copyLastPhoto(_:)), keyEquivalent: "c")
        capItem.submenu = capMenu
        mainMenu.addItem(capItem)

        // 3. Quality Menu (Normal / Raw / 4K)
        let qualItem = NSMenuItem()
        let qualMenu = NSMenu(title: "Quality")
        for (idx, q) in QualityMode.allCases.enumerated() {
            let item = NSMenuItem(title: q.title, action: #selector(selectQualityMode(_:)), keyEquivalent: "\(idx + 1)")
            item.keyEquivalentModifierMask = [.control]
            item.representedObject = q.rawValue
            qualityItems[q] = item
            qualMenu.addItem(item)
        }
        qualMenu.addItem(.separator())
        qualMenu.addItem(withTitle: "Cycle Quality", action: #selector(cycleQualityMode(_:)), keyEquivalent: "e")
        qualItem.submenu = qualMenu
        mainMenu.addItem(qualItem)

        // 4. Filters Menu
        let filItem = NSMenuItem()
        let filMenu = NSMenu(title: "Filters")
        for (idx, filter) in ColorFilter.allCases.enumerated() {
            let item = NSMenuItem(title: filter.title, action: #selector(selectColorFilter(_:)), keyEquivalent: "\(idx + 1)")
            item.representedObject = filter.rawValue
            colorItems[filter] = item
            filMenu.addItem(item)
        }
        filItem.submenu = filMenu
        mainMenu.addItem(filItem)

        // 5. View Menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let toggleWin = NSMenuItem(title: "Return to Menu Bar", action: #selector(toggleBigWindow(_:)), keyEquivalent: "b")
        self.toggleWindowMenuItem = toggleWin
        viewMenu.addItem(toggleWin)
        let pin = NSMenuItem(title: "Always on Top", action: #selector(toggleAlwaysOnTop(_:)), keyEquivalent: "p")
        self.alwaysOnTopMenuItem = pin
        viewMenu.addItem(pin)
        let hideCtrl = NSMenuItem(title: "Hide Corner Controls", action: #selector(toggleHideControls(_:)), keyEquivalent: "h")
        self.hideControlsMenuItem = hideCtrl
        viewMenu.addItem(hideCtrl)
        viewMenu.addItem(.separator())
        let fs = NSMenuItem(title: "Toggle Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fs.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fs)
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // 6. Window Menu
        let winItem = NSMenuItem()
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        winMenu.addItem(.separator())
        winMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        winItem.submenu = winMenu
        mainMenu.addItem(winItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = winMenu
    }

    private func buildContextMenu() -> NSMenu {
        let s = AppSettings.shared
        let menu = NSMenu()

        let winTitle = (bigWindow?.isVisible == true) ? "Close Big Window" : "Open Big Window"
        menu.addItem(withTitle: winTitle, action: #selector(toggleBigWindow(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Moments Gallery", action: #selector(openGallery(_:)), keyEquivalent: "")
        menu.addItem(.separator())

        let mir = NSMenuItem(title: "Mirror Mode", action: #selector(selectMirrorMode(_:)), keyEquivalent: "")
        mir.state = (s.popupMode == .mirror) ? .on : .off
        menu.addItem(mir)

        let cap = NSMenuItem(title: "Capture Mode", action: #selector(selectCaptureMode(_:)), keyEquivalent: "")
        cap.state = (s.popupMode == .capture) ? .on : .off
        menu.addItem(cap)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Take Photo Card", action: #selector(captureNow(_:)), keyEquivalent: "")

        let qualRoot = NSMenuItem(title: "Quality (\(s.qualityMode.title))", action: nil, keyEquivalent: "")
        qualRoot.submenu = canvasBuildQualityMenu()
        menu.addItem(qualRoot)

        let filRoot = NSMenuItem(title: "Filters", action: nil, keyEquivalent: "")
        filRoot.submenu = canvasBuildFilterMenu()
        menu.addItem(filRoot)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Saved Cards", action: #selector(openPhotosFolder(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "System Video Effects…", action: #selector(openVideoEffects(_:)), keyEquivalent: "")
        let loginCtx = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin(_:)), keyEquivalent: "")
        loginCtx.state = s.launchAtLogin ? .on : .off
        menu.addItem(loginCtx)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit CamBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }

    func canvasBuildQualityMenu() -> NSMenu {
        let s = AppSettings.shared
        let menu = NSMenu()
        for q in QualityMode.allCases {
            let item = NSMenuItem(title: q.title, action: #selector(selectQualityMode(_:)), keyEquivalent: "")
            item.representedObject = q.rawValue
            item.state = (s.qualityMode == q) ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    func canvasBuildFilterMenu() -> NSMenu {
        let s = AppSettings.shared
        let menu = NSMenu()
        for filter in ColorFilter.allCases {
            let item = NSMenuItem(title: filter.title, action: #selector(selectColorFilter(_:)), keyEquivalent: "")
            item.representedObject = filter.rawValue
            item.state = (s.colorFilter == filter) ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    // MARK: - Actions & Capture

    @objc private func handleSettingsChange() {
        popoverCanvas?.syncFromSettings()
        bigCanvas?.syncFromSettings()
        applyWindowLevel()
        syncMenuStates()
    }

    private func syncMenuStates() {
        let s = AppSettings.shared
        mirrorModeMenuItem?.state = (s.popupMode == .mirror) ? .on : .off
        captureModeMenuItem?.state = (s.popupMode == .capture) ? .on : .off
        for (q, item) in qualityItems { item.state = (s.qualityMode == q) ? .on : .off }
        for (filter, item) in colorItems { item.state = (s.colorFilter == filter) ? .on : .off }
        alwaysOnTopMenuItem?.state = s.alwaysOnTop ? .on : .off
        hideControlsMenuItem?.state = s.hideControls ? .on : .off
        keepInDockMenuItem?.state = s.keepInDock ? .on : .off
        launchAtLoginMenuItem?.state = s.launchAtLogin ? .on : .off
        toggleWindowMenuItem?.title = (bigWindow?.isVisible == true) ? "Return to Menu Bar" : "Open Big Window"
    }

    @objc private func selectMirrorMode(_ sender: Any?) { AppSettings.shared.popupMode = .mirror }
    @objc private func selectCaptureMode(_ sender: Any?) { AppSettings.shared.popupMode = .capture }

    @objc private func captureNow(_ sender: Any?) {
        AppSettings.shared.popupMode = .capture
        performCapture()
    }

    @objc private func captureWithTimer(_ sender: Any?) {
        AppSettings.shared.popupMode = .capture
        startSelfTimer()
    }

    @objc private func openGallery(_ sender: Any?) {
        if popover.isShown { popover.performClose(nil) }
        NSApp.setActivationPolicy(.regular)
        galleryController.show()
    }

    @objc private func openLatestCard(_ sender: Any?) {
        guard let latest = PhotoStore.shared.listPhotos().first else {
            openGallery(sender)
            return
        }
        if popover.isShown { popover.performClose(nil) }
        NSApp.setActivationPolicy(.regular)
        cardController.showExisting(url: latest.url)
    }

    @objc private func selectQualityMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let q = QualityMode(rawValue: raw) else { return }
        AppSettings.shared.qualityMode = q
        activeCanvases().forEach { $0.showToast("Quality: \(q.title)") }
    }

    @objc private func cycleQualityMode(_ sender: Any?) {
        let next = AppSettings.shared.qualityMode.next
        AppSettings.shared.qualityMode = next
        activeCanvases().forEach { $0.showToast("Quality: \(next.title)") }
    }

    @objc private func selectColorFilter(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let filter = ColorFilter(rawValue: raw) else { return }
        AppSettings.shared.colorFilter = filter
    }

    @objc private func toggleAlwaysOnTop(_ sender: Any?) {
        AppSettings.shared.alwaysOnTop.toggle()
    }

    @objc private func toggleHideControls(_ sender: Any?) {
        AppSettings.shared.hideControls.toggle()
    }

    @objc private func toggleKeepInDock(_ sender: Any?) {
        AppSettings.shared.keepInDock.toggle()
        syncActivationPolicy()
    }

    @objc private func toggleLaunchAtLogin(_ sender: Any?) {
        AppSettings.shared.launchAtLogin.toggle()
        let msg = AppSettings.shared.launchAtLogin ? "Launch at Login: On" : "Launch at Login: Off"
        activeCanvases().forEach { $0.showToast(msg) }
    }

    private func showCameraPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "Camera Access Required"
        alert.informativeText = "CamBar needs camera permission to show your live preview. Enable CamBar in System Settings → Privacy & Security → Camera."
        alert.addButton(withTitle: "Open Camera Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openPhotosFolder(_ sender: Any?) {
        let dir = CameraPipeline.photosDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    @objc private func copyLastPhoto(_ sender: Any?) {
        guard let img = lastCapturedImage else {
            activeCanvases().forEach { $0.showToast("Take a photo first") }
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
        activeCanvases().forEach { $0.showToast("Copied to Clipboard ✓") }
    }

    @objc private func openVideoEffects(_ sender: Any?) {
        pipeline.openSystemVideoEffects()
    }

    @objc private func showAbout(_ sender: Any?) {
        let alert = NSAlert()
        alert.messageText = "CamBar"
        alert.informativeText = """
        Instant mirror camera & Polaroid moment cards for Apple Silicon.
        • Mirror Mode & Capture Mode
        • Face-optimized filters (Soft Glam, Paris, Tokyo, Retro 90s, B&W)
        • Polaroid Cards saved locally to ~/Pictures/CamBar
        """
        alert.alertStyle = .informational
        alert.runModal()
    }

    // MARK: - CameraCanvasDelegate

    func canvas(_ canvas: CameraCanvasView, didSelectMode mode: PopupMode) {
        AppSettings.shared.popupMode = mode
    }

    func canvasDidRequestCapture(_ canvas: CameraCanvasView) { performCapture() }
    func canvasDidRequestTimerCapture(_ canvas: CameraCanvasView) { startSelfTimer() }
    func canvasDidRequestGallery(_ canvas: CameraCanvasView) { openGallery(nil) }

    // MARK: - PhotoCardWindowDelegate & GalleryWindowDelegate

    func photoCardDidRequestGallery(_ controller: PhotoCardWindowController) {
        openGallery(nil)
    }

    func photoCardWindowDidClose(_ controller: PhotoCardWindowController) {
        DispatchQueue.main.async { [weak self] in
            self?.syncActivationPolicy()
        }
    }

    func gallery(_ controller: GalleryWindowController, didSelect item: PhotoItem) {
        NSApp.setActivationPolicy(.regular)
        cardController.showExisting(url: item.url)
    }

    func galleryWindowDidClose(_ controller: GalleryWindowController) {
        DispatchQueue.main.async { [weak self] in
            self?.syncActivationPolicy()
        }
    }

    // MARK: - Capture & Timer Helpers

    private func activeCanvases() -> [CameraCanvasView] {
        var list: [CameraCanvasView] = []
        if popover.isShown { list.append(popoverCanvas) }
        if bigWindow?.isVisible == true, let bc = bigCanvas { list.append(bc) }
        return list
    }

    private func performCapture() {
        cancelCountdown()
        shutterSound?.stop()
        shutterSound?.play()
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        activeCanvases().forEach { $0.triggerShutterFlash() }

        pipeline.capturePhoto { [weak self] url, image in
            guard let self else { return }
            if let url, let image {
                self.lastCapturedImage = image
                NSApp.setActivationPolicy(.regular)
                self.cardController.showNewCapture(url: url, capturedImage: image)
            } else {
                self.activeCanvases().forEach { $0.showToast("Capture failed") }
            }
        }
    }

    private func startSelfTimer() {
        if countdownTimer != nil {
            cancelCountdown()
            return
        }
        countdownRemaining = 3
        tickCountdown()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.countdownRemaining -= 1
            if self.countdownRemaining <= 0 {
                self.performCapture()
            } else {
                self.tickCountdown()
            }
        }
    }

    private func tickCountdown() {
        tickSound?.stop()
        tickSound?.play()
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        activeCanvases().forEach { $0.setCountdown(countdownRemaining) }
    }

    private func cancelCountdown() {
        countdownTimer?.invalidate()
        countdownTimer = nil
        activeCanvases().forEach { $0.setCountdown(nil) }
    }
}
