import XCTest
@testable import FolioCore

final class FolioUpdateTests: XCTestCase {
    func testOnlyOfficialAssetsFromSameReleaseAreAccepted() throws {
        func asset(_ name: String, _ path: String, kind: ReleaseAssetKind = .zip) -> ReleaseAssetInfo {
            ReleaseAssetInfo(name: name, downloadURL: "https://github.com/\(path)/\(name)", sizeBytes: 1, kind: kind)
        }
        let path = "infinition/folio/releases/download/v2"
        let zip = asset("Folio.zip", path)
        let checksum = asset("checksums-sha256.txt", path, kind: .checksums)
        try FolioUpdate.validateRelease(asset: zip, checksum: checksum, tag: "v2")
        XCTAssertThrowsError(try FolioUpdate.validateRelease(asset: zip, checksum: nil, tag: "v2"))
        XCTAssertThrowsError(try FolioUpdate.validateRelease(asset: zip, checksum: checksum, tag: "v1"))
        let other = asset("Folio.zip", "other/folio/releases/download/v2")
        XCTAssertThrowsError(try FolioUpdate.validateRelease(asset: other, checksum: checksum, tag: "v2"))
    }

    @MainActor
    func testFolioUpdatesLast() {
        let asset = ReleaseAssetInfo(name: "app.dmg", downloadURL: "", sizeBytes: 1, kind: .dmg)
        let repos = ["Folio", "One", "Two"].map {
            TrackedRepo(owner: "infinition", repo: $0, installedAppPath: "/test", installedVersion: "1",
                        latestVersion: "2", latestAsset: asset)
        }
        XCTAssertEqual(FolioCoordinator.updateOrder(repos).map(\.repo), ["One", "Two", "Folio"])
    }

    func testAtomicReplacementAndRollbackOnHelperFailure() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        func makeApp(_ version: String) throws -> URL {
            let app = root.appendingPathComponent("V\(version).app")
            let executable = app.appendingPathComponent("Contents/MacOS/Folio")
            try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: URL(fileURLWithPath: "/usr/bin/true"), to: executable)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            let plist = [
                "CFBundleIdentifier": FolioUpdate.bundleID, "CFBundleShortVersionString": version,
                "CFBundleExecutable": "Folio", "CFBundlePackageType": "APPL"
            ]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: app.appendingPathComponent("Contents/Info.plist"))
            try AppInstallerService.runCommand("/usr/bin/codesign", arguments: ["--force", "--sign", "-", app.path])
            return app
        }
        let current = try makeApp("1")
        let staged = try makeApp("2")
        let scanner = LocalAppScanner()
        var attempted = false
        XCTAssertThrowsError(try FolioUpdate.replace(staged: staged, running: current, version: "2", clearQuarantine: false) {
            helper, destination in
            attempted = true
            XCTAssertEqual(scanner.readAppInfo(at: destination)?.version, "2")
            XCTAssertTrue(helper.path.contains("Previous.app"))
            throw CocoaError(.fileNoSuchFile)
        })
        XCTAssertTrue(attempted)
        XCTAssertEqual(scanner.readAppInfo(at: current)?.version, "1")
        XCTAssertThrowsError(try FolioUpdate.replace(staged: staged, running: current, version: "3", clearQuarantine: false))
        XCTAssertEqual(scanner.readAppInfo(at: current)?.version, "1")
        let result = try FolioUpdate.replace(staged: staged, running: current, version: "2", clearQuarantine: true) { _, _ in }
        XCTAssertEqual(result.installedVersion, "2")
        XCTAssertEqual(scanner.readAppInfo(at: current)?.version, "2")
    }
}
