import Darwin
import Foundation

enum FolioUpdate {
    static let bundleID = "com.infinition.Folio"

    static func validateRelease(asset: ReleaseAssetInfo, checksum: ReleaseAssetInfo?, tag: String?) throws {
        guard let tag, !tag.isEmpty, let checksum, checksum.kind == .checksums,
              checksum.name == "checksums-sha256.txt", asset.kind != .checksums else {
            throw AppInstallError.invalidFolio
        }
        for item in [asset, checksum] {
            guard let url = URL(string: item.downloadURL), url.scheme == "https",
                  url.host == "github.com", url.port == nil,
                  url.pathComponents == ["/", "infinition", "folio", "releases", "download", tag, item.name] else {
                throw AppInstallError.invalidFolio
            }
        }
    }

    static func validateBundle(_ app: URL, version: String, current: LocalAppInfo) throws -> LocalAppInfo {
        let binary = app.appendingPathComponent("Contents/MacOS/Folio")
        guard current.bundleIdentifier == bundleID,
              let info = LocalAppScanner().readAppInfo(at: app),
              info.bundleIdentifier == bundleID, info.version == version,
              VersionComparator.compare(version, current.version) != .orderedAscending,
              FileManager.default.isExecutableFile(atPath: binary.path),
              binary.resolvingSymlinksInPath().path == app.deletingLastPathComponent()
                .resolvingSymlinksInPath().appendingPathComponent(app.lastPathComponent)
                .appendingPathComponent("Contents/MacOS/Folio").path else {
            throw AppInstallError.invalidFolio
        }
        return info
    }

    /// The caller can quit only after both the atomic exchange and helper launch succeed.
    static func replace(
        staged: URL, running: URL, version: String, clearQuarantine: Bool,
        startHelper: (URL, URL) throws -> Void = launchHelper
    ) throws -> InstallOutcome {
        let fm = FileManager.default
        guard let current = LocalAppScanner().readAppInfo(at: running),
              running.pathExtension == "app", running.resolvingSymlinksInPath().path == running.path else {
            throw AppInstallError.invalidFolio
        }
        let folder = running.deletingLastPathComponent().appendingPathComponent(".folio-update-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let previous = folder.appendingPathComponent("Previous.app")
        var retainBackup = false
        defer { if !retainBackup { try? fm.removeItem(at: folder) } }

        try fm.copyItem(at: staged, to: previous)
        let info = try validateBundle(previous, version: version, current: current)
        if clearQuarantine { try AppInstallerService.runCommand("/usr/bin/xattr", arguments: ["-cr", previous.path]) }
        try AppInstallerService.runCommand("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", previous.path])
        guard renamex_np(previous.path, running.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        retainBackup = true
        do {
            try startHelper(previous.appendingPathComponent("Contents/Helpers/FolioRelaunch"), running)
        } catch {
            if renamex_np(previous.path, running.path, UInt32(RENAME_SWAP)) == 0 { retainBackup = false }
            throw error
        }
        return InstallOutcome(
            installedAppPath: running.path, appName: info.name, bundleIdentifier: bundleID,
            installedVersion: info.version, verifiedChecksum: true,
            clearedQuarantine: clearQuarantine, relaunched: false
        )
    }

    private static func launchHelper(_ executable: URL, _ destination: URL) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = [String(getpid()), destination.path]
        try process.run()
    }
}
