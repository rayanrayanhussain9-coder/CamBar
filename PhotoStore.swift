import Foundation
import Cocoa

struct PhotoItem: Equatable {
    let url: URL
    let date: Date

    var filename: String { url.lastPathComponent }

    var formattedCardDate: String {
        let fmt = DateFormatter()
        fmt.dateFormat = "dd - MM - yyyy"
        return fmt.string(from: date)
    }
}

final class PhotoStore {
    static let shared = PhotoStore()
    static let didChangeNotification = Notification.Name("CamBarPhotosDidChange")

    private var captions: [String: String] = [:]

    var photosDirectory: URL { CameraPipeline.photosDirectory }
    private var captionsURL: URL { photosDirectory.appendingPathComponent(".captions.json") }

    private init() {
        loadCaptions()
    }

    func listPhotos() -> [PhotoItem] {
        let fm = FileManager.default
        let dirs = [
            photosDirectory,
            photosDirectory.appendingPathComponent("Cards", isDirectory: true)
        ]

        var allURLs: [URL] = []
        for dir in dirs {
            if let urls = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) {
                allURLs.append(contentsOf: urls)
            }
        }

        let items: [PhotoItem] = allURLs.compactMap { url in
            let ext = url.pathExtension.lowercased()
            guard ext == "png" || ext == "jpg" || ext == "jpeg" else { return nil }
            let vals = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey])
            if let size = vals?.fileSize, size == 0 { return nil }
            let date = vals?.creationDate ?? vals?.contentModificationDate ?? Date()
            return PhotoItem(url: url, date: date)
        }
        return items.sorted { $0.date > $1.date }
    }

    func caption(for url: URL) -> String {
        captions[url.lastPathComponent] ?? ""
    }

    func setCaption(_ text: String, for url: URL) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            captions.removeValue(forKey: url.lastPathComponent)
        } else {
            captions[url.lastPathComponent] = trimmed
        }
        saveCaptions()
    }

    func notifyPhotosChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
        }
    }

    private func loadCaptions() {
        guard let data = try? Data(contentsOf: captionsURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return
        }
        captions = dict
    }

    private func saveCaptions() {
        try? FileManager.default.createDirectory(at: photosDirectory, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(captions) {
            try? data.write(to: captionsURL, options: .atomic)
        }
    }
}
