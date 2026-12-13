import Foundation

public struct FolioSettings: Codable, Equatable, Sendable {
    /// Update check interval in hours (`0` means manual only).
    public var checkIntervalHours: Int
    public var clearQuarantineOnInstall: Bool
    public var relaunchRunningAppOnUpdate: Bool
    public var verifyChecksums: Bool
    public var includePreReleases: Bool
    public var launchAtLogin: Bool
    public var language: AppLanguage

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
        self.language = try c.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .system
    }
}

public final class SettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let storageKey: String

    public init(defaults: UserDefaults = .standard, storageKey: String = "com.infinition.Folio.settings.v1") {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    public func load() -> FolioSettings {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(FolioSettings.self, from: data) else {
            return FolioSettings()
        }
        return decoded
    }

    public func save(_ settings: FolioSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
