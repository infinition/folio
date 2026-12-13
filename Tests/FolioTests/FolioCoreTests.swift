import XCTest
@testable import FolioCore

final class FolioCoreTests: XCTestCase {
    func testRepoSlugParsingVariants() {
        XCTAssertEqual(RepoSlug.parse("infinition/headroom"), RepoSlug(owner: "infinition", repo: "headroom"))
        XCTAssertEqual(RepoSlug.parse("https://github.com/infinition/tuckbar"), RepoSlug(owner: "infinition", repo: "tuckbar"))
        XCTAssertEqual(RepoSlug.parse("https://github.com/infinition/nook/releases/latest"), RepoSlug(owner: "infinition", repo: "nook"))
        XCTAssertEqual(RepoSlug.parse("github.com/infinition/folio.git"), RepoSlug(owner: "infinition", repo: "folio"))
        XCTAssertNil(RepoSlug.parse("just-one-word"))
        XCTAssertNil(RepoSlug.parse("   "))
        XCTAssertNil(RepoSlug.parse("../evil"))
    }

    func testVersionComparatorHandlesSemVerAndPrefixes() {
        XCTAssertEqual(VersionComparator.compare("v1.1.0", "1.0.1"), .orderedDescending)
        XCTAssertEqual(VersionComparator.compare("v1.10.0", "v1.2.9"), .orderedDescending)
        XCTAssertEqual(VersionComparator.compare("1.0.0", "v1.0.0"), .orderedSame)
        XCTAssertEqual(VersionComparator.compare("1.0.0", "1.0.0-beta.1"), .orderedDescending)
        XCTAssertEqual(VersionComparator.compare("1.0.0-alpha.1", "1.0.0-beta.1"), .orderedAscending)
        XCTAssertEqual(VersionComparator.compare("2.0", "2.0.0"), .orderedSame)
    }

    func testAssetSelectorPicksBestMacOSPackageAndChecksum() {
        let assets = [
            RawReleaseAsset(name: "App-1.2.0-windows-x64.exe", downloadURL: "https://example.com/win.exe", sizeBytes: 1000),
            RawReleaseAsset(name: "App-1.2.0-linux-x86_64.AppImage", downloadURL: "https://example.com/lin.appimage", sizeBytes: 1000),
            RawReleaseAsset(name: "App-1.2.0-macos-x86_64.dmg", downloadURL: "https://example.com/intel.dmg", sizeBytes: 2000),
            RawReleaseAsset(name: "App-1.2.0-macos-arm64.zip", downloadURL: "https://example.com/arm.zip", sizeBytes: 2100),
            RawReleaseAsset(name: "App-1.2.0-macos-arm64.dmg", downloadURL: "https://example.com/arm.dmg", sizeBytes: 2200),
            RawReleaseAsset(name: "checksums-sha256.txt", downloadURL: "https://example.com/sums.txt", sizeBytes: 256)
        ]

        let armPick = ReleaseAssetSelector.selectBestMacAsset(from: assets, hostArch: .arm64)
        XCTAssertEqual(armPick?.name, "App-1.2.0-macos-arm64.zip")
        XCTAssertEqual(armPick?.kind, .zip)

        let intelPick = ReleaseAssetSelector.selectBestMacAsset(from: assets, hostArch: .x86_64)
        XCTAssertEqual(intelPick?.name, "App-1.2.0-macos-x86_64.dmg")
        XCTAssertEqual(intelPick?.kind, .dmg)

        let checksum = ReleaseAssetSelector.selectChecksumAsset(from: assets)
        XCTAssertEqual(checksum?.name, "checksums-sha256.txt")
    }

    func testSHA256ChecksumParser() {
        let sumA = String(repeating: "a", count: 64)
        let sumB = String(repeating: "b", count: 64)
        let text = """
        \(sumA)  dist/Headroom-1.1.0-macos-arm64.dmg
        \(sumB) *Headroom-1.1.0-macos-arm64.zip
        """
        XCTAssertEqual(
            ReleaseAssetSelector.parseSHA256(from: text, matchingFilename: "Headroom-1.1.0-macos-arm64.dmg"),
            sumA
        )
        XCTAssertEqual(
            ReleaseAssetSelector.parseSHA256(from: text, matchingFilename: "Headroom-1.1.0-macos-arm64.zip"),
            sumB
        )
        XCTAssertNil(
            ReleaseAssetSelector.parseSHA256(from: text, matchingFilename: "Other.zip")
        )
    }

    func testSettingsAndLibraryStoreRoundTrip() {
        let suite = "com.infinition.Folio.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = SettingsStore(defaults: defaults, storageKey: "settings")
        let custom = FolioSettings(
            checkIntervalHours: 12,
            clearQuarantineOnInstall: true,
            relaunchRunningAppOnUpdate: false,
            verifyChecksums: true,
            includePreReleases: true,
            launchAtLogin: true,
            language: .fr
        )
        store.save(custom)
        XCTAssertEqual(store.load(), custom)

        let clamped = FolioSettings(checkIntervalHours: 999)
        XCTAssertEqual(clamped.checkIntervalHours, 6)

        let tmpFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("folio-lib-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tmpFile) }

        let libStore = LibraryStore(fileURL: tmpFile)
        let repo = TrackedRepo(
            owner: "infinition",
            repo: "headroom",
            installedAppPath: "/Applications/Headroom.app",
            installedVersion: "1.0.1",
            latestVersion: "1.1.0",
            latestAsset: ReleaseAssetInfo(name: "Headroom-1.1.0-macos-arm64.zip", downloadURL: "https://example.com/a.zip", sizeBytes: 1234, kind: .zip)
        )
        XCTAssertEqual(repo.status, .updateAvailable)
        libStore.save([repo])
        XCTAssertEqual(libStore.load(), [repo])
    }
}
