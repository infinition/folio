import AppKit
import Foundation

public struct LocalAppInfo: Equatable, Sendable {
    public let name: String
    public let bundleIdentifier: String?
    public let version: String
    public let path: String

    public init(name: String, bundleIdentifier: String?, version: String, path: String) {
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.path = path
    }
}

/// On-demand scanner of `/Applications` and `~/Applications`.
/// Zero background FSEvents or timers; runs strictly when checking updates or rendering the library.
public final class LocalAppScanner: @unchecked Sendable {
    public init() {}

    public func scanInstalledApps() -> [LocalAppInfo] {
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]

        var apps: [LocalAppInfo] = []
        for root in roots {
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for url in urls where url.pathExtension == "app" {
                if let info = readAppInfo(at: url) {
                    apps.append(info)
                }
            }
        }
        return apps
    }

    public func readAppInfo(at appURL: URL) -> LocalAppInfo? {
        guard FileManager.default.fileExists(atPath: appURL.path) else { return nil }
        let plistURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }

        let shortVersion = (dict["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleVersion = (dict["CFBundleVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = (shortVersion?.isEmpty == false ? shortVersion : bundleVersion) ?? "0.0.0"

        let displayName = (dict["CFBundleDisplayName"] as? String)
            ?? (dict["CFBundleName"] as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let bundleID = dict["CFBundleIdentifier"] as? String

        return LocalAppInfo(
            name: displayName,
            bundleIdentifier: bundleID,
            version: version,
            path: appURL.path
        )
    }

    /// Matches a tracked GitHub repo against locally installed macOS apps.
    public func matchRepo(_ repo: TrackedRepo, against installedApps: [LocalAppInfo]) -> LocalAppInfo? {
        if repo.isFolio {
            if Bundle.main.bundleIdentifier == FolioUpdate.bundleID {
                return readAppInfo(at: Bundle.main.bundleURL)
            }
            return installedApps.first { $0.bundleIdentifier == FolioUpdate.bundleID }
        }
        if let path = repo.installedAppPath,
           let direct = readAppInfo(at: URL(fileURLWithPath: path)) {
            return direct
        }

        if let expectedBundleID = repo.installedBundleID?.lowercased(),
           let byBundle = installedApps.first(where: { $0.bundleIdentifier?.lowercased() == expectedBundleID }) {
            return byBundle
        }

        let candidates = candidateAppNames(for: repo)
        for app in installedApps {
            let normalizedFile = normalizeName(URL(fileURLWithPath: app.path).deletingPathExtension().lastPathComponent)
            let normalizedDisplay = normalizeName(app.name)
            if candidates.contains(normalizedFile) || candidates.contains(normalizedDisplay) {
                return app
            }
        }
        return nil
    }

    public func candidateAppNames(for repo: TrackedRepo) -> Set<String> {
        var names = Set<String>()
        if let expected = repo.expectedAppName {
            names.insert(normalizeName(expected))
        }
        names.insert(normalizeName(repo.displayName))
        names.insert(normalizeName(repo.repo))
        if let assetName = repo.latestAsset?.name {
            // e.g. "Headroom-1.1.0-macos-arm64.dmg" -> "headroom"
            let stem = assetName.split(separator: "-").first.map(String.init) ?? assetName
            let clean = normalizeName(stem)
            if clean.count >= 3 {
                names.insert(clean)
            }
        }
        return names
    }

    private func normalizeName(_ raw: String) -> String {
        var s = raw.lowercased()
        if s.hasSuffix(".app") {
            s = String(s.dropLast(4))
        }
        return s.filter { $0.isLetter || $0.isNumber }
    }

    @MainActor
    public static func icon(forAppPath path: String?) -> NSImage? {
        guard let path, FileManager.default.fileExists(atPath: path) else { return nil }
        return NSWorkspace.shared.icon(forFile: path)
    }
}
