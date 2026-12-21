import Foundation

public struct ReleaseFetchResult: Sendable {
    public let notModified: Bool
    public let eTag: String?
    public let tagName: String?
    public let version: String?
    public let releaseNotes: String?
    public let publishedAt: Date?
    public let htmlURL: String?
    public let macAsset: ReleaseAssetInfo?
    public let checksumAsset: ReleaseAssetInfo?
}

public enum GitHubReleasesError: Error, Sendable {
    case invalidURL
    case notFound
    case rateLimited
    case unauthorized
    case httpError(Int)
    case decodingFailed
}

extension L10n {
    func message(for error: Error) -> String {
        if let install = error as? AppInstallError { return installationMessage(install) }
        guard let github = error as? GitHubReleasesError else { return error.localizedDescription }
        switch github {
        case .invalidURL: return t("github.invalid")
        case .notFound: return t("github.missing")
        case .rateLimited: return t("github.quota")
        case .unauthorized: return t("github.unauthorized")
        case .httpError(let code): return t("github.http", ["code": String(code)])
        case .decodingFailed: return t("github.invalid_response")
        }
    }
}

/// Official GitHub REST + GraphQL client for checking macOS releases and discovering user repos.
/// Uses conditional ETag headers (`If-None-Match`) so unchanged releases return 304 without burning rate limit.
public final class GitHubReleasesService: Sendable {
    let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchLatestRelease(
        owner: String,
        repo: String,
        includePreReleases: Bool,
        eTag: String?,
        token: String?,
        requireMacHint: Bool = false
    ) async throws -> ReleaseFetchResult {
        let endpoint = includePreReleases
            ? "https://api.github.com/repos/\(owner)/\(repo)/releases?per_page=5"
            : "https://api.github.com/repos/\(owner)/\(repo)/releases/latest"

        guard let url = URL(string: endpoint) else {
            throw GitHubReleasesError.invalidURL
        }

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("Folio-macOS", forHTTPHeaderField: "User-Agent")
        if let token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let eTag, !eTag.isEmpty {
            req.setValue(eTag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubReleasesError.decodingFailed
        }

        if http.statusCode == 304 {
            return ReleaseFetchResult(
                notModified: true,
                eTag: http.value(forHTTPHeaderField: "ETag") ?? eTag,
                tagName: nil,
                version: nil,
                releaseNotes: nil,
                publishedAt: nil,
                htmlURL: nil,
                macAsset: nil,
                checksumAsset: nil
            )
        }

        if http.statusCode == 404 {
            throw GitHubReleasesError.notFound
        }
        if http.statusCode == 401 {
            if token != nil {
                return try await fetchLatestRelease(owner: owner, repo: repo, includePreReleases: includePreReleases,
                                                    eTag: eTag, token: nil, requireMacHint: requireMacHint)
            }
            throw GitHubReleasesError.unauthorized
        }
        if http.statusCode == 429 || (http.statusCode == 403 && http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0") {
            throw GitHubReleasesError.rateLimited
        }
        guard (200...299).contains(http.statusCode) else {
            throw GitHubReleasesError.httpError(http.statusCode)
        }

        let responseETag = http.value(forHTTPHeaderField: "ETag")
        let releaseDict: [String: Any]

        if includePreReleases {
            guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                  let first = list.first(where: { ($0["draft"] as? Bool) != true }) else {
                throw GitHubReleasesError.notFound
            }
            releaseDict = first
        } else {
            guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw GitHubReleasesError.decodingFailed
            }
            releaseDict = dict
        }

        return parseReleaseDictionary(releaseDict, repository: repo, eTag: responseETag, requireMacHint: requireMacHint)
    }

    public func fetchViewerLogin(token: String) async throws -> String {
        guard let url = URL(string: "https://api.github.com/user") else {
            throw GitHubReleasesError.invalidURL
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("Folio-macOS", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw GitHubReleasesError.decodingFailed }
        if http.statusCode == 401 { throw GitHubReleasesError.unauthorized }
        guard (200...299).contains(http.statusCode),
              let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let login = dict["login"] as? String else {
            throw GitHubReleasesError.decodingFailed
        }
        return login
    }

    /// Discovers up to 100 recently pushed repositories owned by the authenticated GitHub user
    /// that publish a macOS release asset (.dmg or .zip) in a single lightweight GraphQL request.
    public func discoverUserMacOSRepos(
        token: String,
        installedApps: [LocalAppInfo]
    ) async throws -> (viewerLogin: String, repos: [DiscoveredGitHubRepo]) {
        guard let url = URL(string: "https://api.github.com/graphql") else {
            throw GitHubReleasesError.invalidURL
        }

        let query = """
        query {
          viewer {
            login
            repositories(first: 100, ownerAffiliations: OWNER, isArchived: false, orderBy: {field: PUSHED_AT, direction: DESC}) {
              nodes {
                name
                description
                owner { login }
                latestRelease {
                  tagName
                  description
                  publishedAt
                  url
                  releaseAssets(first: 20) {
                    nodes {
                      name
                      downloadUrl
                      size
                    }
                  }
                }
              }
            }
          }
        }
        """

        let body = try JSONSerialization.data(withJSONObject: ["query": query])
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("Folio-macOS", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubReleasesError.decodingFailed
        }
        if http.statusCode == 401 { throw GitHubReleasesError.unauthorized }
        guard (200...299).contains(http.statusCode) else {
            throw GitHubReleasesError.httpError(http.statusCode)
        }

        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dataNode = root["data"] as? [String: Any],
              let viewer = dataNode["viewer"] as? [String: Any],
              let login = viewer["login"] as? String,
              let reposNode = viewer["repositories"] as? [String: Any],
              let nodes = reposNode["nodes"] as? [[String: Any]] else {
            throw GitHubReleasesError.decodingFailed
        }

        let iso = ISO8601DateFormatter()
        let scanner = LocalAppScanner()
        var discovered: [DiscoveredGitHubRepo] = []

        for node in nodes {
            guard let repoName = node["name"] as? String,
                  let ownerDict = node["owner"] as? [String: Any],
                  let ownerLogin = ownerDict["login"] as? String,
                  let release = node["latestRelease"] as? [String: Any],
                  let tagName = release["tagName"] as? String,
                  let assetsNode = release["releaseAssets"] as? [String: Any],
                  let assetNodes = assetsNode["nodes"] as? [[String: Any]] else {
                continue
            }

            let rawAssets: [RawReleaseAsset] = assetNodes.compactMap { a in
                guard let name = a["name"] as? String,
                      let dl = a["downloadUrl"] as? String else { return nil }
                let size = (a["size"] as? NSNumber)?.uint64Value ?? 0
                return RawReleaseAsset(name: name, downloadURL: dl, sizeBytes: size)
            }

            guard let macAsset = ReleaseAssetSelector.selectBestMacAsset(from: rawAssets, requireMacHint: true, repository: repoName) else {
                continue
            }
            let checksumAsset = ReleaseAssetSelector.selectChecksumAsset(from: rawAssets)
            let published = (release["publishedAt"] as? String).flatMap { iso.date(from: $0) }
            let htmlURL = release["url"] as? String
            let notes = release["description"] as? String
            let desc = (node["description"] as? String) ?? ""

            let probe = TrackedRepo(owner: ownerLogin, repo: repoName, latestAsset: macAsset)
            let localMatch = scanner.matchRepo(probe, against: installedApps)

            discovered.append(
                DiscoveredGitHubRepo(
                    owner: ownerLogin,
                    repo: repoName,
                    description: desc,
                    latestTag: tagName,
                    asset: macAsset,
                    checksumAsset: checksumAsset,
                    publishedAt: published,
                    htmlURL: htmlURL,
                    releaseNotes: notes,
                    isInstalledLocally: localMatch != nil,
                    installedVersion: localMatch?.version
                )
            )
        }

        return (login, discovered)
    }

    private func parseReleaseDictionary(_ dict: [String: Any], repository: String, eTag: String?, requireMacHint: Bool) -> ReleaseFetchResult {
        let iso = ISO8601DateFormatter()
        let tag = dict["tag_name"] as? String
        let version = tag.map { VersionComparator.normalize($0) }
        let notes = dict["body"] as? String
        let published = (dict["published_at"] as? String).flatMap { iso.date(from: $0) }
        let htmlURL = dict["html_url"] as? String

        let assetDicts = (dict["assets"] as? [[String: Any]]) ?? []
        let rawAssets: [RawReleaseAsset] = assetDicts.compactMap { a in
            guard let name = a["name"] as? String,
                  let dl = a["browser_download_url"] as? String else {
                return nil
            }
            let size = (a["size"] as? NSNumber)?.uint64Value ?? 0
            return RawReleaseAsset(name: name, downloadURL: dl, sizeBytes: size)
        }

        let macAsset = ReleaseAssetSelector.selectBestMacAsset(from: rawAssets, requireMacHint: requireMacHint, repository: repository)
        let checksumAsset = ReleaseAssetSelector.selectChecksumAsset(from: rawAssets)

        return ReleaseFetchResult(
            notModified: false,
            eTag: eTag,
            tagName: tag,
            version: version,
            releaseNotes: notes,
            publishedAt: published,
            htmlURL: htmlURL,
            macAsset: macAsset,
            checksumAsset: checksumAsset
        )
    }
}
