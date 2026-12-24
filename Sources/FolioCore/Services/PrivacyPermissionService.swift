import Foundation
import SQLite3

/// A macOS privacy (TCC) permission category mapped to its service name and UI strings.
public struct PrivacyPermissionCategory: Identifiable, Hashable, Sendable {
    /// Full TCC service identifier, e.g. `kTCCServiceCamera`.
    public let id: String
    /// Service name passed to `tccutil reset`, without the `kTCCService` prefix.
    public let tccutilService: String
    /// Localization key for the category title. Nil for unknown services found in the database.
    public let titleKey: String?
    public let iconName: String

    public init(id: String, tccutilService: String, titleKey: String?, iconName: String) {
        self.id = id
        self.tccutilService = tccutilService
        self.titleKey = titleKey
        self.iconName = iconName
    }

    @MainActor
    public func title(_ l10n: L10n) -> String {
        guard let titleKey else { return tccutilService }
        return l10n.t(titleKey)
    }
}

/// Known privacy categories presented in the Permissions tab, ordered by how often developers hit them.
public enum PrivacyPermissionCatalog {
    public static let all: [PrivacyPermissionCategory] = [
        category("Camera", "camera", "permissions.category.camera"),
        category("Microphone", "mic", "permissions.category.microphone"),
        category("ScreenCapture", "rectangle.dashed.badge.record", "permissions.category.screen_recording"),
        category("Accessibility", "accessibility", "permissions.category.accessibility"),
        category("ListenEvent", "keyboard", "permissions.category.input_monitoring"),
        category("SystemPolicyAllFiles", "internaldrive", "permissions.category.full_disk_access"),
        category("AppleEvents", "gearshape.2", "permissions.category.automation"),
        category("Photos", "photo.on.rectangle", "permissions.category.photos"),
        category("AddressBook", "person.crop.circle", "permissions.category.contacts"),
        category("Calendar", "calendar", "permissions.category.calendars"),
        category("Reminders", "list.bullet", "permissions.category.reminders"),
        category("SystemPolicyDesktopFolder", "folder", "permissions.category.desktop_folder"),
        category("SystemPolicyDocumentsFolder", "folder", "permissions.category.documents_folder"),
        category("SystemPolicyDownloadsFolder", "arrow.down.circle", "permissions.category.downloads_folder"),
        category("SystemPolicyNetworkVolumes", "externaldrive.connected.to.line.below", "permissions.category.network_volumes"),
        category("SystemPolicyRemovableVolumes", "externaldrive", "permissions.category.removable_volumes"),
        category("BluetoothAlways", "dot.radiowaves.left.and.right", "permissions.category.bluetooth"),
        category("LocalNetwork", "network", "permissions.category.local_network"),
        category("Location", "location", "permissions.category.location"),
        category("SpeechRecognition", "waveform", "permissions.category.speech_recognition"),
        category("MediaLibrary", "music.note", "permissions.category.media_library"),
        category("Motion", "figure.walk", "permissions.category.motion"),
        category("PostEvent", "cursorarrow.click", "permissions.category.system_events"),
        category("DeveloperTool", "hammer", "permissions.category.developer_tool")
    ]

    private static let byService: [String: PrivacyPermissionCategory] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.id, $0) }
    )
    private static let orderIndex: [String: Int] = Dictionary(
        uniqueKeysWithValues: all.enumerated().map { ($1.id, $0) }
    )

    public static func category(forService service: String) -> PrivacyPermissionCategory {
        if let known = byService[service] {
            return known
        }
        let prefix = "kTCCService"
        let short = service.hasPrefix(prefix) ? String(service.dropFirst(prefix.count)) : service
        return PrivacyPermissionCategory(
            id: service,
            tccutilService: short,
            titleKey: nil,
            iconName: "lock.shield"
        )
    }

    public static func sortIndex(for category: PrivacyPermissionCategory) -> Int {
        orderIndex[category.id] ?? Int.max
    }

    private static func category(_ service: String, _ icon: String, _ titleKey: String) -> PrivacyPermissionCategory {
        PrivacyPermissionCategory(
            id: "kTCCService\(service)",
            tccutilService: service,
            titleKey: titleKey,
            iconName: icon
        )
    }
}

/// One recorded permission for an app.
public struct PrivacyCategoryGrant: Identifiable, Equatable, Sendable {
    public var id: String { category.id }
    public let category: PrivacyPermissionCategory
    public let granted: Bool
    public let lastModified: Date?

    public init(category: PrivacyPermissionCategory, granted: Bool, lastModified: Date? = nil) {
        self.category = category
        self.granted = granted
        self.lastModified = lastModified
    }
}

/// All recorded privacy permissions for a single app bundle identifier.
public struct AppPrivacyPermission: Identifiable, Equatable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    public var appName: String
    public var appPath: String?
    public var categories: [PrivacyCategoryGrant]

    public init(bundleID: String, appName: String? = nil, appPath: String? = nil, categories: [PrivacyCategoryGrant]) {
        self.bundleID = bundleID
        self.appName = appName ?? bundleID
        self.appPath = appPath
        self.categories = categories
    }

    public var grantedCount: Int { categories.filter(\.granted).count }
}

/// Raw row read from the TCC access table.
public struct PrivacyAccessRow: Equatable, Sendable {
    public let bundleID: String
    public let service: String
    public let granted: Bool
    public let lastModified: Date?

    public init(bundleID: String, service: String, granted: Bool, lastModified: Date? = nil) {
        self.bundleID = bundleID
        self.service = service
        self.granted = granted
        self.lastModified = lastModified
    }
}

public struct PermissionLoadOutcome: Equatable, Sendable {
    public let apps: [AppPrivacyPermission]
    public let isDatabaseReadable: Bool
    public let databasePath: String?

    public init(apps: [AppPrivacyPermission], isDatabaseReadable: Bool, databasePath: String? = nil) {
        self.apps = apps
        self.isDatabaseReadable = isDatabaseReadable
        self.databasePath = databasePath
    }
}

public struct PermissionResetOutcome: Equatable, Sendable {
    public let succeeded: Bool
    public let message: String

    public init(succeeded: Bool, message: String) {
        self.succeeded = succeeded
        self.message = message
    }
}

/// Reads the user privacy database (read-only) and resets decisions through `tccutil`.
/// Reading the database requires Full Disk Access for the calling app; resetting does not.
public final class PrivacyPermissionService: @unchecked Sendable {
    public static let userDatabasePath = "~/Library/Application Support/com.apple.TCC/TCC.db"
    public static let systemDatabasePath = "/Library/Application Support/com.apple.TCC/TCC.db"
    public static let tccutilPath = "/usr/bin/tccutil"

    public init() {}

    public static var databaseCandidates: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            home + "/Library/Application Support/com.apple.TCC/TCC.db",
            systemDatabasePath
        ]
    }

    public static func isValidBundleIdentifier(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 255 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
        guard value.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return false }
        return value.contains(".") || value.count >= 3
    }

    public static func resetArguments(service: String?, bundleID: String) -> [String] {
        ["reset", service ?? "All", bundleID]
    }

    /// Loads apps that have a privacy record, using the first readable TCC database.
    public func loadApps() -> PermissionLoadOutcome {
        for path in Self.databaseCandidates {
            if let rows = readAccessRows(atPath: path) {
                return PermissionLoadOutcome(
                    apps: Self.group(rows: rows),
                    isDatabaseReadable: true,
                    databasePath: path
                )
            }
        }
        return PermissionLoadOutcome(apps: [], isDatabaseReadable: false, databasePath: nil)
    }

    /// Groups raw TCC rows by bundle identifier and category. Pure function, covered by unit tests.
    public static func group(rows: [PrivacyAccessRow]) -> [AppPrivacyPermission] {
        var byBundle: [String: [String: PrivacyAccessRow]] = [:]
        for row in rows where !row.bundleID.isEmpty {
            let existing = byBundle[row.bundleID]?[row.service]
            if let existing {
                let merged = PrivacyAccessRow(
                    bundleID: row.bundleID,
                    service: row.service,
                    granted: existing.granted || row.granted,
                    lastModified: [existing.lastModified, row.lastModified].compactMap { $0 }.max()
                )
                byBundle[row.bundleID]?[row.service] = merged
            } else {
                byBundle[row.bundleID, default: [:]][row.service] = row
            }
        }

        return byBundle.map { bundleID, services in
            let grants = services.values
                .map { row in
                    PrivacyCategoryGrant(
                        category: PrivacyPermissionCatalog.category(forService: row.service),
                        granted: row.granted,
                        lastModified: row.lastModified
                    )
                }
                .sorted { lhs, rhs in
                    let li = PrivacyPermissionCatalog.sortIndex(for: lhs.category)
                    let ri = PrivacyPermissionCatalog.sortIndex(for: rhs.category)
                    if li != ri { return li < ri }
                    return lhs.category.id.localizedCaseInsensitiveCompare(rhs.category.id) == .orderedAscending
                }
            return AppPrivacyPermission(bundleID: bundleID, categories: grants)
        }
        .sorted { $0.bundleID.localizedCaseInsensitiveCompare($1.bundleID) == .orderedAscending }
    }

    /// Runs `tccutil reset <service|All> <bundleID>` off the main thread by callers.
    public func reset(service: String?, bundleID: String) -> PermissionResetOutcome {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isValidBundleIdentifier(trimmed) else {
            return PermissionResetOutcome(succeeded: false, message: "Invalid bundle identifier")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.tccutilPath)
        process.arguments = Self.resetArguments(service: service, bundleID: trimmed)
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return PermissionResetOutcome(succeeded: false, message: error.localizedDescription)
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if process.terminationStatus == 0 {
            return PermissionResetOutcome(succeeded: true, message: output)
        }
        let detail = output.isEmpty ? "tccutil exited with status \(process.terminationStatus)" : output
        return PermissionResetOutcome(succeeded: false, message: detail)
    }

    // MARK: - SQLite Reading

    private func readAccessRows(atPath path: String) -> [PrivacyAccessRow]? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT client, service, auth_value, last_modified FROM access WHERE client_type = 0 AND client != ''"
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            return nil
        }
        defer { sqlite3_finalize(statement) }

        var rows: [PrivacyAccessRow] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let clientC = sqlite3_column_text(statement, 0),
                  let serviceC = sqlite3_column_text(statement, 1) else { continue }
            let client = String(cString: clientC)
            let service = String(cString: serviceC)
            let authValue = sqlite3_column_int(statement, 2)
            let modified = sqlite3_column_type(statement, 3) == SQLITE_NULL
                ? nil
                : Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(statement, 3)))
            rows.append(PrivacyAccessRow(
                bundleID: client,
                service: service,
                granted: authValue == 2 || authValue == 3,
                lastModified: modified
            ))
        }
        return rows
    }
}
