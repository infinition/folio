import Foundation

enum GitHubAccount {
    static let builtIn = "infinition"
    static let folioID = "\(builtIn)/folio"

    static func parse(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for prefix in ["https://github.com/", "http://github.com/", "github.com/", "@"] {
            if name.hasPrefix(prefix) {
                name.removeFirst(prefix.count)
                break
            }
        }
        if name.hasSuffix("/") { name.removeLast() }
        guard (1...39).contains(name.count), !name.hasPrefix("-"), !name.hasSuffix("-"),
              !name.contains("--"), name.utf8.allSatisfy({
                  (97...122).contains($0) || (48...57).contains($0) || $0 == 45
              }) else { return nil }
        return name
    }
}

extension TrackedRepo {
    var isFolio: Bool { id == GitHubAccount.folioID }

    mutating func matchLocalApp(in apps: [LocalAppInfo], scanner: LocalAppScanner) {
        let match = scanner.matchRepo(self, against: apps)
        installedAppPath = match?.path
        installedVersion = match?.version
        if let match {
            installedBundleID = match.bundleIdentifier
            displayName = match.name
        }
    }
}
