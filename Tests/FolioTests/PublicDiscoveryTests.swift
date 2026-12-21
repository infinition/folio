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
