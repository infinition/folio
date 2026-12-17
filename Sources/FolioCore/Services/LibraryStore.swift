import Foundation

public struct LibraryStore: Sendable {
    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = FolioDataDirectory.fileURL(named: "library.json")
        }
    }

    public func load() -> [TrackedRepo] {
        guard let data = try? Data(contentsOf: fileURL),
              let repos = try? JSONDecoder().decode([TrackedRepo].self, from: data) else {
            return []
        }
        return repos
    }

    public func save(_ repos: [TrackedRepo]) {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(repos)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Keep UI responsive even if disk write fails transiently.
        }
    }
}

enum FolioDataDirectory {
    static func fileURL(named filename: String) -> URL {
        let fileManager = FileManager.default
        let supportRoot = (fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support"))
            .appendingPathComponent("Folio", isDirectory: true)
        let legacyURL = supportRoot.appendingPathComponent(filename)
        let cloudRoot = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)

        guard fileManager.fileExists(atPath: cloudRoot.path) else {
            return legacyURL
        }

        let folioCloudRoot = cloudRoot.appendingPathComponent("Folio", isDirectory: true)
        let cloudURL = folioCloudRoot.appendingPathComponent(filename)
        do {
            try fileManager.createDirectory(at: folioCloudRoot, withIntermediateDirectories: true)
            if !fileManager.fileExists(atPath: cloudURL.path), fileManager.fileExists(atPath: legacyURL.path) {
                try fileManager.copyItem(at: legacyURL, to: cloudURL)
            }
            return cloudURL
        } catch {
            return legacyURL
        }
    }
}
