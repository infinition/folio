import Foundation

public enum ReleaseAssetKind: String, Codable, Equatable, Sendable {
    case zip
    case dmg
    case checksums
}

public struct ReleaseAssetInfo: Codable, Equatable, Sendable {
    public let name: String
    public let downloadURL: String
    public let sizeBytes: UInt64
    public let kind: ReleaseAssetKind

    public init(name: String, downloadURL: String, sizeBytes: UInt64, kind: ReleaseAssetKind) {
        self.name = name
        self.downloadURL = downloadURL
        self.sizeBytes = sizeBytes
        self.kind = kind
    }
}

public enum RepoInstallStatus: Equatable, Sendable {
    case updateAvailable
    case upToDate
    case notInstalled
    case noMacAsset
}

public struct TrackedRepo: Codable, Identifiable, Equatable, Sendable {
    public var id: String { "\(owner.lowercased())/\(repo.lowercased())" }
    public let owner: String
    public let repo: String
    public var displayName: String
    /// Nil for individually tracked repositories, including legacy library entries.
    public var sourceAccount: String?
    public var expectedAppName: String?
    public var installedAppPath: String?
    public var installedBundleID: String?
    public var installedVersion: String?
    public var latestVersion: String?
    public var latestTag: String?
    public var latestReleaseNotes: String?
    public var latestPublishedAt: Date?
    public var latestHTMLURL: String?
    public var latestAsset: ReleaseAssetInfo?
    public var checksumAsset: ReleaseAssetInfo?
    public var eTag: String?
    public var lastCheckedAt: Date?
    public var lastError: String?

    public var fullName: String { "\(owner)/\(repo)" }

    public var status: RepoInstallStatus {
        guard latestAsset != nil || installedAppPath != nil else {
            return .noMacAsset
        }
        guard let installed = installedVersion, !installed.isEmpty, installedAppPath != nil else {
            return latestAsset != nil ? .notInstalled : .noMacAsset
        }
        guard let latest = latestVersion, !latest.isEmpty else {
            return .upToDate
        }
        if VersionComparator.compare(latest, installed) == .orderedDescending && latestAsset != nil {
            return .updateAvailable
        }
        return .upToDate
    }

    public var hasUpdate: Bool {
        status == .updateAvailable
    }

    public init(
        owner: String,
        repo: String,
        displayName: String? = nil,
        expectedAppName: String? = nil,
        installedAppPath: String? = nil,
        installedBundleID: String? = nil,
        installedVersion: String? = nil,
        latestVersion: String? = nil,
        latestTag: String? = nil,
        latestReleaseNotes: String? = nil,
        latestPublishedAt: Date? = nil,
        latestHTMLURL: String? = nil,
        latestAsset: ReleaseAssetInfo? = nil,
        checksumAsset: ReleaseAssetInfo? = nil,
        eTag: String? = nil,
        lastCheckedAt: Date? = nil,
        lastError: String? = nil
    ) {
        self.owner = owner
        self.repo = repo
        self.displayName = displayName ?? repo
        self.expectedAppName = expectedAppName
        self.installedAppPath = installedAppPath
        self.installedBundleID = installedBundleID
        self.installedVersion = installedVersion
        self.latestVersion = latestVersion
        self.latestTag = latestTag
        self.latestReleaseNotes = latestReleaseNotes
        self.latestPublishedAt = latestPublishedAt
        self.latestHTMLURL = latestHTMLURL
        self.latestAsset = latestAsset
        self.checksumAsset = checksumAsset
        self.eTag = eTag
        self.lastCheckedAt = lastCheckedAt
        self.lastError = lastError
    }
}

public struct DiscoveredGitHubRepo: Identifiable, Equatable, Sendable {
    public var id: String { "\(owner.lowercased())/\(repo.lowercased())" }
    public let owner: String
    public let repo: String
    public let description: String
    public let latestTag: String
    public let asset: ReleaseAssetInfo
    public let checksumAsset: ReleaseAssetInfo?
    public let publishedAt: Date?
    public let htmlURL: String?
    public let releaseNotes: String?
    public let isInstalledLocally: Bool
    public let installedVersion: String?

    public var fullName: String { "\(owner)/\(repo)" }
}

public struct RepoSlug: Equatable, Sendable {
    public let owner: String
    public let repo: String

    public var fullName: String { "\(owner)/\(repo)" }
    public var normalizedKey: String { "\(owner.lowercased())/\(repo.lowercased())" }

    /// Parses inputs such as `"infinition/headroom"`, `"https://github.com/infinition/headroom"`,
    /// `"github.com/infinition/headroom/releases"`, or `"infinition/headroom.git"`.
    public static func parse(_ raw: String) -> RepoSlug? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        for prefix in ["https://github.com/", "http://github.com/", "github.com/"] {
            if cleaned.lowercased().hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                break
            }
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = cleaned.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }

        let owner = parts[0]
        var repo = parts[1]
        if repo.lowercased().hasSuffix(".git") {
            repo = String(repo.dropLast(4))
        }
        guard isValidSegment(owner), isValidSegment(repo) else { return nil }
        return RepoSlug(owner: owner, repo: repo)
    }

    private static func isValidSegment(_ s: String) -> Bool {
        guard !s.isEmpty, s != ".", s != ".." else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}

/// Semantic version comparator tolerant of leading `v` prefixes, variable segment lengths, and prerelease suffixes.
public enum VersionComparator {
    public static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("v") {
            let next = s.dropFirst()
            if let first = next.first, first.isNumber {
                s = String(next)
            }
        }
        return s
    }

    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = split(normalize(lhs))
        let b = split(normalize(rhs))

        let maxCount = max(a.numbers.count, b.numbers.count)
        for i in 0..<maxCount {
            let av = i < a.numbers.count ? a.numbers[i] : 0
            let bv = i < b.numbers.count ? b.numbers[i] : 0
            if av < bv { return .orderedAscending }
            if av > bv { return .orderedDescending }
        }

        // Stable release > prerelease (e.g. 1.0.0 > 1.0.0-beta.1)
        switch (a.prerelease, b.prerelease) {
        case (nil, nil):
            return .orderedSame
        case (nil, .some):
            return .orderedDescending
        case (.some, nil):
            return .orderedAscending
        case (.some(let ap), .some(let bp)):
            return ap.localizedStandardCompare(bp)
        }
    }

    private static func split(_ version: String) -> (numbers: [Int], prerelease: String?) {
        let noBuild = version.split(separator: "+", maxSplits: 1).first.map(String.init) ?? version
        let dashParts = noBuild.split(separator: "-", maxSplits: 1)
        let core = dashParts.first.map(String.init) ?? ""
        let prerelease = dashParts.count > 1 ? String(dashParts[1]) : nil

        let numbers = core.split(separator: ".").map { segment -> Int in
            let digits = segment.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
        return (numbers, prerelease)
    }
}
