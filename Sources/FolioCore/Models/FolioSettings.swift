import Foundation

public struct FolioSettings: Codable, Equatable, Sendable {
    /// Update check interval in hours (`0` means manual only).
    public var checkIntervalHours: Int
    public var clearQuarantineOnInstall: Bool
    public var relaunchRunningAppOnUpdate: Bool
    public var verifyChecksums: Bool
    public var includePreReleases: Bool
    public var launchAtLogin: Bool
    public var includeInfinition: Bool = true
    public var followedAccounts: [String] = []
    public var excludedRepoIDs: Set<String> = []
    public var language: AppLanguage

    var activeAccounts: [String] {
        followedAccounts + (includeInfinition ? [GitHubAccount.builtIn] : [])
    }

    public static let allowedCheckHours = [0, 3, 6, 12, 24]

    public init(
        checkIntervalHours: Int = 6,
        clearQuarantineOnInstall: Bool = true,
        relaunchRunningAppOnUpdate: Bool = true,
        verifyChecksums: Bool = true,
        includePreReleases: Bool = false,
        launchAtLogin: Bool = false,
        language: AppLanguage = .system
    ) {
        self.checkIntervalHours = Self.allowedCheckHours.contains(checkIntervalHours) ? checkIntervalHours : 6
        self.clearQuarantineOnInstall = clearQuarantineOnInstall
        self.relaunchRunningAppOnUpdate = relaunchRunningAppOnUpdate
        self.verifyChecksums = verifyChecksums
        self.includePreReleases = includePreReleases
        self.launchAtLogin = launchAtLogin
        self.language = language
    }

    private enum CodingKeys: String, CodingKey {
        case checkIntervalHours
        case clearQuarantineOnInstall
        case relaunchRunningAppOnUpdate
        case verifyChecksums
        case includePreReleases
        case launchAtLogin
        case includeInfinition, followedAccounts, excludedRepoIDs
        case language
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawHours = try c.decodeIfPresent(Int.self, forKey: .checkIntervalHours) ?? 6
        self.checkIntervalHours = Self.allowedCheckHours.contains(rawHours) ? rawHours : 6
        self.clearQuarantineOnInstall = try c.decodeIfPresent(Bool.self, forKey: .clearQuarantineOnInstall) ?? true
        self.relaunchRunningAppOnUpdate = try c.decodeIfPresent(Bool.self, forKey: .relaunchRunningAppOnUpdate) ?? true
        self.verifyChecksums = try c.decodeIfPresent(Bool.self, forKey: .verifyChecksums) ?? true
        self.includePreReleases = try c.decodeIfPresent(Bool.self, forKey: .includePreReleases) ?? false
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.includeInfinition = try c.decodeIfPresent(Bool.self, forKey: .includeInfinition) ?? true
        let accounts = try c.decodeIfPresent([String].self, forKey: .followedAccounts) ?? []
        self.followedAccounts = Set(accounts.compactMap(GitHubAccount.parse)).subtracting([GitHubAccount.builtIn]).sorted()
        self.excludedRepoIDs = try c.decodeIfPresent(Set<String>.self, forKey: .excludedRepoIDs) ?? []
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
    }
}

public final class SettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey: String
    private let fileURL: URL?

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "com.infinition.Folio.settings.v1",
        fileURL: URL? = nil
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        self.fileURL = fileURL ?? (storageKey == "com.infinition.Folio.settings.v1"
            ? FolioDataDirectory.fileURL(named: "settings.json")
            : nil)
    }

    public func load() -> FolioSettings {
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(FolioSettings.self, from: data) {
            defaults.set(data, forKey: storageKey)
            return decoded
        }
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(FolioSettings.self, from: data) else {
            return FolioSettings()
        }
        if let fileURL {
            write(data, to: fileURL)
        }
        return decoded
    }

    public func save(_ settings: FolioSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: storageKey)
            if let fileURL {
                write(data, to: fileURL)
            }
        }
    }

    private func write(_ data: Data, to url: URL) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            // Keep the in-memory and UserDefaults settings available if iCloud is unavailable.
        }
    }
}
