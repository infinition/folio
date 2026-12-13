import Foundation

public struct LibraryStore: Sendable {
    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.fileURL = appSupport
                .appendingPathComponent("Folio", isDirectory: true)
                .appendingPathComponent("library.json")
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
