import XCTest
@testable import FolioCore

final class PublicDiscoveryTests: XCTestCase {
    func testAccountOrRepository() {
        for input in ["infinition", " @Infinition ", "https://github.com/Infinition/", "github.com/infinition"] {
            XCTAssertEqual(GitHubAccount.parse(input), "infinition")
        }
        for input in ["", "-name", "a--b", "a b", "https://example.com/user", "user/app", "../"] {
            XCTAssertNil(GitHubAccount.parse(input))
        }
        XCTAssertEqual(RepoSlug.parse("user/app")?.normalizedKey, "user/app")
    }

    func testLegacySettingsAndOptOut() throws {
        var settings = try JSONDecoder().decode(FolioSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(settings.activeAccounts, ["infinition"])
        settings.includeInfinition = false
        settings.followedAccounts = ["other"]
        settings.excludedRepoIDs = ["other/old"]
        let saved = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(FolioSettings.self, from: saved)
        XCTAssertEqual(restored, settings)
        XCTAssertEqual(restored.activeAccounts, ["other"])
    }

    func testAccountDiscoveryNeedsMacEvidence() {
        func pick(_ file: String) -> String? {
            ReleaseAssetSelector.selectBestMacAsset(
                from: [.init(name: file, downloadURL: "", sizeBytes: 1)], hostArch: .arm64, requireMacHint: true
            )?.name
        }
        for name in ["site.zip", "app-win.zip", "app-windows.zip", "test-macos-dsym.zip", "Linux.zip"] {
            XCTAssertNil(pick(name))
        }
        for name in ["App.dmg", "My.app.zip", "Tool-darwin-arm64.zip", "Test-mac.zip"] {
            XCTAssertEqual(pick(name), name)
        }
    }

    func testAppPackageWinsOverAuxiliaryArchive() {
        let names = ["runners-macos-universal.zip", "Example_1.0_universal.dmg"]
        let assets = names.map { RawReleaseAsset(name: $0, downloadURL: "", sizeBytes: 1) }
        XCTAssertEqual(ReleaseAssetSelector.selectBestMacAsset(from: assets, repository: "example")?.name, names.last)
    }

    @MainActor
    func testUnfollowingPreservesManualEntriesAndRemovals() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults, storageKey: "settings")
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: path) }
        let library = LibraryStore(fileURL: path)
        let manual = TrackedRepo(owner: "infinition", repo: "manual")
        var auto = TrackedRepo(owner: "infinition", repo: "auto")
        auto.sourceAccount = "infinition"
        library.save([manual, auto])
        let coordinator = FolioCoordinator(settingsStore: store, libraryStore: library)
        coordinator.updateSettings { $0.includeInfinition = false }
        XCTAssertEqual(library.load(), [manual])
        XCTAssertFalse(store.load().includeInfinition)
        store.save(FolioSettings())
        library.save([auto])
        let active = FolioCoordinator(settingsStore: store, libraryStore: library)
        active.removeRepo(auto)
        XCTAssertTrue(store.load().excludedRepoIDs.contains(auto.id))
    }

    func testPaginationPartialResultsAndResume() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DiscoveryProtocol.self]
        let client = GitHubReleasesService(session: URLSession(configuration: config))
        let suite = UUID().uuidString
        let cache = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { cache.removePersistentDomain(forName: suite) }
        let first = try await client.discoverPublicApps(
            account: "test", excluding: [], includePreReleases: false, token: nil, budget: 2, cache: cache
        )
        XCTAssertTrue(first.incomplete)
        XCTAssertEqual(first.repos.map(\.id), ["test/first"])
        let second = try await client.discoverPublicApps(
            account: "test", excluding: ["test/first"], includePreReleases: false, token: nil, budget: 1, cache: cache
        )
        XCTAssertFalse(second.incomplete)
        XCTAssertEqual(second.repos.map(\.id), ["test/last"])
        XCTAssertEqual(second.repos.first?.sourceAccount, "test")
    }
}

private final class DiscoveryProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let body: String
        if url.path == "/users/test/repos" {
            let names = url.query!.hasSuffix("page=1") ? ["first"] + Array(repeating: "site", count: 99) : ["last"]
            body = "[" + names.map { "{\"name\":\"\($0)\",\"owner\":{\"login\":\"test\"}}" }.joined(separator: ",") + "]"
        } else {
            let file = url.path.contains("/site/") ? "site.zip" : "App.dmg"
            body = """
            {"tag_name":"v2","assets":[{"name":"\(file)","browser_download_url":"https://github.com/test/file"}]}
            """
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
