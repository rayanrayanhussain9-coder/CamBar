import Foundation
import Cocoa

enum PopupMode: String, CaseIterable {
    case mirror = "mirror"
    case capture = "capture"

    var title: String {
        switch self {
        case .mirror: return "Mirror"
        case .capture: return "Capture"
        }
    }
}

enum QualityMode: String, CaseIterable {
    case normal = "normal"
    case raw = "raw"
    case uhd4k = "4k"

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .raw: return "Raw"
        case .uhd4k: return "4K"
        }
    }

    var badge: String {
        switch self {
        case .normal: return "Normal"
        case .raw: return "Raw"
        case .uhd4k: return "4K"
        }
    }

    var next: QualityMode {
        let all = Self.allCases
        let idx = (all.firstIndex(of: self) ?? 0) + 1
        return all[idx % all.count]
    }
}

enum ColorFilter: String, CaseIterable {
    case none = "none"
    case softGlam = "softGlam"
    case paris = "paris"
    case tokyo = "tokyo"
    case retro90s = "retro90s"
    case bw = "bw"

    var title: String {
        switch self {
        case .none: return "Normal"
        case .softGlam: return "Soft Glam"
        case .paris: return "Paris"
        case .tokyo: return "Tokyo"
        case .retro90s: return "Retro 90s"
        case .bw: return "B&W"
        }
    }

    var badge: String {
        switch self {
        case .none: return "Filters"
        case .softGlam: return "Glam"
        case .paris: return "Paris"
        case .tokyo: return "Tokyo"
        case .retro90s: return "90s"
        case .bw: return "B&W"
        }
    }

    var needsFaceTracking: Bool {
        self == .softGlam || self == .paris
    }
}

final class AppSettings {
    static let shared = AppSettings()
    static let didChangeNotification = Notification.Name("CamBarSettingsDidChange")

    private let defaults = UserDefaults.standard
    private let lock = NSLock()

    private var _popupMode: PopupMode
    private var _qualityMode: QualityMode
    private var _colorFilter: ColorFilter
    private var _alwaysOnTop: Bool
    private var _hideControls: Bool
    private var _keepInDock: Bool
    private var _launchAtLogin: Bool

    private init() {
        _popupMode = PopupMode(rawValue: defaults.string(forKey: "popupMode") ?? "") ?? .mirror
        _qualityMode = QualityMode(rawValue: defaults.string(forKey: "qualityMode") ?? "") ?? .uhd4k
        _colorFilter = ColorFilter(rawValue: defaults.string(forKey: "colorFilter") ?? "") ?? .none
        _alwaysOnTop = defaults.object(forKey: "alwaysOnTop") as? Bool ?? false
        _hideControls = defaults.object(forKey: "hideControls") as? Bool ?? false
        _keepInDock = defaults.object(forKey: "keepInDock") as? Bool ?? false
        _launchAtLogin = defaults.object(forKey: "launchAtLogin") as? Bool ?? true
    }

    var popupMode: PopupMode {
        get { lock.withLock { _popupMode } }
        set {
            lock.withLock { _popupMode = newValue; defaults.set(newValue.rawValue, forKey: "popupMode") }
            notify()
        }
    }

    var qualityMode: QualityMode {
        get { lock.withLock { _qualityMode } }
        set {
            lock.withLock { _qualityMode = newValue; defaults.set(newValue.rawValue, forKey: "qualityMode") }
            notify()
        }
    }

    var colorFilter: ColorFilter {
        get { lock.withLock { _colorFilter } }
        set {
            lock.withLock { _colorFilter = newValue; defaults.set(newValue.rawValue, forKey: "colorFilter") }
            notify()
        }
    }

    var alwaysOnTop: Bool {
        get { lock.withLock { _alwaysOnTop } }
        set {
            lock.withLock { _alwaysOnTop = newValue; defaults.set(newValue, forKey: "alwaysOnTop") }
            notify()
        }
    }

    var hideControls: Bool {
        get { lock.withLock { _hideControls } }
        set {
            lock.withLock { _hideControls = newValue; defaults.set(newValue, forKey: "hideControls") }
            notify()
        }
    }

    var keepInDock: Bool {
        get { lock.withLock { _keepInDock } }
        set {
            lock.withLock { _keepInDock = newValue; defaults.set(newValue, forKey: "keepInDock") }
            notify()
        }
    }

    var launchAtLogin: Bool {
        get { lock.withLock { _launchAtLogin } }
        set {
            lock.withLock { _launchAtLogin = newValue; defaults.set(newValue, forKey: "launchAtLogin") }
            LaunchAtLogin.sync(enabled: newValue)
            notify()
        }
    }

    private func notify() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }
}

enum LaunchAtLogin {
    private static let label = "com.rayan.cambar"

    private static var plistURL: URL {
        let agents = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        return agents.appendingPathComponent("\(label).plist")
    }

    static func sync(enabled: Bool) {
        let fm = FileManager.default
        let url = plistURL
        if enabled {
            let appPath = Bundle.main.bundlePath
            guard appPath.hasSuffix(".app") else { return }
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": ["/usr/bin/open", "-g", appPath],
                "RunAtLoad": true
            ]
            if let existing = NSDictionary(contentsOf: url) as? [String: Any],
               let args = existing["ProgramArguments"] as? [String],
               args == ["/usr/bin/open", "-g", appPath],
               (existing["RunAtLoad"] as? Bool) == true {
                return
            }
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: url, options: .atomic)
            }
        } else if fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: url)
            DispatchQueue.global(qos: .utility).async {
                runLaunchctl(["bootout", "gui/\(getuid())/\(label)"])
            }
        }
    }

    private static func runLaunchctl(_ args: [String]) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = args
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try? task.run()
        task.waitUntilExit()
    }
}
