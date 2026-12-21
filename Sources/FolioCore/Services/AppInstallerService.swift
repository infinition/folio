import AppKit
import CryptoKit
import Foundation

public struct InstallOutcome: Sendable {
    public let installedAppPath: String
    public let appName: String
    public let bundleIdentifier: String?
    public let installedVersion: String
    public let verifiedChecksum: Bool
    public let clearedQuarantine: Bool
    public let relaunched: Bool
}

public enum AppInstallError: Error, Sendable {
    case missingAsset
    case downloadFailed
    case checksumMismatch(expected: String, actual: String)
    case extractionFailed(String)
    case appBundleNotFound
    case installCopyFailed(String)

    case invalidFolio
    case checksumUnavailable
}

extension L10n {
    func installationMessage(_ error: AppInstallError) -> String {
        switch error {
        case .missingAsset: return t("install.missing")
        case .downloadFailed: return t("install.download_error")
        case .checksumMismatch: return t("install.mismatch")
        case .checksumUnavailable: return t("install.no_checksum")
        case .invalidFolio: return t("install.invalid_folio")
        case .extractionFailed(let detail): return t("install.extraction", ["detail": detail])
        case .appBundleNotFound: return t("install.no_bundle")
        case .installCopyFailed(let detail): return t("install.copy", ["detail": detail])
        }
    }
}

public enum InstallStage: Equatable, Sendable {
    case downloading
    case verifyingChecksum
    case extracting
    case installing
}

/// Downloads, verifies SHA-256, extracts (.zip / .dmg), gracefully stops running instances,
/// installs into `/Applications`, clears quarantine (`xattr -cr`), and optionally relaunches.
public final class AppInstallerService: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func install(
        asset: ReleaseAssetInfo,
        checksumAsset: ReleaseAssetInfo?,
        token: String?,
        verifyChecksums: Bool,
        clearQuarantine: Bool,
        relaunchIfRunning: Bool,
        repositoryID: String? = nil,
        releaseTag: String? = nil,
        onStage: @escaping @Sendable (InstallStage) -> Void
    ) async throws -> InstallOutcome {
        let updatingFolio = repositoryID == GitHubAccount.folioID
        if updatingFolio {
            try FolioUpdate.validateRelease(asset: asset, checksum: checksumAsset, tag: releaseTag)
        }
        let fm = FileManager.default
        let stagingDir = fm.temporaryDirectory.appendingPathComponent("Folio-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer {
            try? fm.removeItem(at: stagingDir)
        }

        // 1. Download release package
        onStage(.downloading)
        guard let downloadURL = URL(string: asset.downloadURL), downloadURL.scheme == "https",
              !asset.name.contains("/"), !asset.name.isEmpty else {
            throw AppInstallError.downloadFailed
        }
        let archiveURL = stagingDir.appendingPathComponent(asset.name)
        try await downloadFile(from: downloadURL, to: archiveURL, token: token)

        // 2. Verify SHA-256 checksum if available
        var didVerifyChecksum = false
        if verifyChecksums || updatingFolio,
           let checksumAsset,
           let checksumURL = URL(string: checksumAsset.downloadURL) {
            onStage(.verifyingChecksum)
            if let checksumText = try? await downloadText(from: checksumURL, token: token),
               let expectedHash = ReleaseAssetSelector.parseSHA256(from: checksumText, matchingFilename: asset.name) {
                let actualHash = try computeSHA256(of: archiveURL)
                if actualHash != expectedHash {
                    throw AppInstallError.checksumMismatch(expected: expectedHash, actual: actualHash)
                }
                didVerifyChecksum = true
            }
        }

        if updatingFolio && !didVerifyChecksum { throw AppInstallError.checksumUnavailable }

        // 3. Extract .zip or mount .dmg and locate .app bundle
        onStage(.extracting)
        let extractedDir = stagingDir.appendingPathComponent("extracted", isDirectory: true)
        try fm.createDirectory(at: extractedDir, withIntermediateDirectories: true)

        let stagedAppURL: URL
        switch asset.kind {
        case .zip:
            try Self.runCommand("/usr/bin/ditto", arguments: ["-xk", archiveURL.path, extractedDir.path])
            guard let found = findAppBundle(in: extractedDir) else {
                throw AppInstallError.appBundleNotFound
            }
            stagedAppURL = found

        case .dmg:
            let mountDir = stagingDir.appendingPathComponent("mount", isDirectory: true)
            try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)
            try Self.runCommand(
                "/usr/bin/hdiutil",
                arguments: ["attach", archiveURL.path, "-nobrowse", "-quiet", "-readonly", "-mountpoint", mountDir.path]
            )
            defer {
                _ = try? Self.runCommand("/usr/bin/hdiutil", arguments: ["detach", mountDir.path, "-quiet", "-force"])
            }
            guard let mountedApp = findAppBundle(in: mountDir) else {
                throw AppInstallError.appBundleNotFound
            }
            let copied = extractedDir.appendingPathComponent(mountedApp.lastPathComponent)
            try Self.runCommand("/usr/bin/ditto", arguments: [mountedApp.path, copied.path])
            stagedAppURL = copied

        case .checksums:
            throw AppInstallError.missingAsset
        }

        // 4. Inspect staged bundle metadata
        let scanner = LocalAppScanner()
        guard let stagedInfo = scanner.readAppInfo(at: stagedAppURL) else {
            throw AppInstallError.appBundleNotFound
        }
        onStage(.installing)
        if updatingFolio, let releaseTag {
            return try FolioUpdate.replace(
                staged: stagedAppURL, running: Bundle.main.bundleURL,
                version: VersionComparator.normalize(releaseTag), clearQuarantine: clearQuarantine
            )
        }
        let targetAppName = stagedAppURL.lastPathComponent
        let destAppURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
            .appendingPathComponent(targetAppName)

        // 5. Gracefully quit running instances before replacing
        guard stagedInfo.bundleIdentifier?.lowercased() != FolioUpdate.bundleID.lowercased(),
              targetAppName.lowercased() != "folio.app",
              destAppURL.resolvingSymlinksInPath() != Bundle.main.bundleURL.resolvingSymlinksInPath(),
              scanner.readAppInfo(at: destAppURL)?.bundleIdentifier != FolioUpdate.bundleID else {
            throw AppInstallError.invalidFolio
        }
        var wasRunning = false
        if let bundleID = stagedInfo.bundleIdentifier,
           bundleID != Bundle.main.bundleIdentifier {
            wasRunning = await terminateRunningAppIfNeeded(bundleIdentifier: bundleID)
        }

        // 6. Replace destination bundle in /Applications
        do {
            if fm.fileExists(atPath: destAppURL.path) {
                try fm.removeItem(at: destAppURL)
            }
            try Self.runCommand("/usr/bin/ditto", arguments: [stagedAppURL.path, destAppURL.path])
        } catch {
            throw AppInstallError.installCopyFailed(error.localizedDescription)
        }

        // 7. Clear quarantine extended attributes (`xattr -cr`) for ad-hoc open-source builds
        var didClearQuarantine = false
        if clearQuarantine {
            if (try? Self.runCommand("/usr/bin/xattr", arguments: ["-cr", destAppURL.path])) != nil {
                didClearQuarantine = true
            }
        }

        // 8. Relaunch automatically if the app was running before the update
        var didRelaunch = false
        if wasRunning && relaunchIfRunning {
            didRelaunch = await relaunchApp(at: destAppURL)
        }

        let finalInfo = scanner.readAppInfo(at: destAppURL)
        return InstallOutcome(
            installedAppPath: destAppURL.path,
            appName: finalInfo?.name ?? destAppURL.deletingPathExtension().lastPathComponent,
            bundleIdentifier: finalInfo?.bundleIdentifier,
            installedVersion: finalInfo?.version ?? stagedInfo.version,
            verifiedChecksum: didVerifyChecksum,
            clearedQuarantine: didClearQuarantine,
            relaunched: didRelaunch
        )
    }

    private func downloadFile(from url: URL, to destURL: URL, token: String?) async throws {
        var req = URLRequest(url: url)
        req.timeoutInterval = 180
        req.setValue("Folio-macOS", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty, url.scheme == "https", url.host == "github.com" || url.host == "api.github.com" {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (tempURL, response) = try await session.download(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AppInstallError.downloadFailed
        }
        try FileManager.default.moveItem(at: tempURL, to: destURL)
    }

    private func downloadText(from url: URL, token: String?) async throws -> String {
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        req.setValue("Folio-macOS", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty, url.scheme == "https", url.host == "github.com" || url.host == "api.github.com" {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AppInstallError.downloadFailed
        }
        return String(decoding: data, as: UTF8.self)
    }

    public func computeSHA256(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 65_536) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func findAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        guard let topItems = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        if let direct = topItems.first(where: { $0.pathExtension == "app" }) {
            return direct
        }

        // Fallback: search one level deeper (some zip archives wrap the .app inside a folder)
        for item in topItems {
            if let nested = try? fm.contentsOfDirectory(
                at: item,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ),
               let app = nested.first(where: { $0.pathExtension == "app" }) {
                return app
            }
        }
        return nil
    }

    @MainActor
    private func terminateRunningAppIfNeeded(bundleIdentifier: String) async -> Bool {
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        guard !instances.isEmpty else { return false }
        for app in instances {
            _ = app.terminate()
        }
        let deadline = Date().addingTimeInterval(2.5)
        while Date() < deadline {
            if instances.allSatisfy({ $0.isTerminated }) {
                break
            }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        return true
    }

    @MainActor
    private func relaunchApp(at appURL: URL) async -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
            return true
        } catch {
            return false
        }
    }

    static func runCommand(_ launchPath: String, arguments: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = arguments
        let errPipe = Pipe()
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        if proc.terminationStatus != 0 {
            let errStr = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw AppInstallError.extractionFailed(errStr.isEmpty ? "Exit status \(proc.terminationStatus)" : errStr)
        }
    }
}
