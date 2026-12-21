import Foundation

struct PublicDiscoveryResult: Sendable {
    var repos: [TrackedRepo] = []
    var incomplete = false
}

private struct PublicRepository: Decodable {
    let name: String
    let language: String?
    let description: String?
    let topics: [String]?
    let pushed_at: String?
    let disabled: Bool?
    let owner: Owner
    struct Owner: Decodable { let login: String }

    // Seed the first anonymous batch with known packages. The live repo list remains authoritative.
    private static let starterRepos: Set<String> = [
        "aguacate", "albedo", "axolotl", "capybara", "coatpad", "dockdock", "dopamine", "dow",
        "folio", "headroom", "langolier", "liveframe", "nook", "omni", "opennib", "paradigm-memory",
        "photodrop", "scriptorium", "sculpt-rs", "tuckbar"
    ]

    var priority: Int {
        if owner.login.lowercased() == GitHubAccount.builtIn {
            if name.lowercased() == "folio" { return 4 }
            if Self.starterRepos.contains(name.lowercased()) { return 3 }
        }
        let tags = Set(topics ?? [])
        if language == "Swift" || language == "Objective-C" ||
            !tags.isDisjoint(with: ["macos", "appkit", "swiftui", "apple-silicon"]) ||
            description?.localizedCaseInsensitiveContains("macOS") == true { return 2 }
        if !tags.isDisjoint(with: ["desktop-app", "tauri", "electron", "egui", "wgpu"]) { return 1 }
        return 0
    }
}

extension GitHubReleasesService {
    func discoverPublicApps(
        account: String, excluding: Set<String>, includePreReleases: Bool,
        token: String?, budget: Int, cache: UserDefaults = .standard
    ) async throws -> PublicDiscoveryResult {
        guard let login = GitHubAccount.parse(account) else { throw GitHubReleasesError.invalidURL }
        var entries = [PublicRepository]()
        var page = 1
        var credential = token
        while true {
            try Task.checkCancellation()
            let endpoint = "https://api.github.com/users/\(login)/repos?type=owner&sort=pushed&per_page=100&page=\(page)"
            guard let url = URL(string: endpoint) else { throw GitHubReleasesError.invalidURL }
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.setValue("Folio-macOS", forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            if let credential { request.setValue("Bearer \(credential)", forHTTPHeaderField: "Authorization") }
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw GitHubReleasesError.decodingFailed }
            switch http.statusCode {
            case 401 where credential != nil:
                credential = nil
                continue
            case 404: throw GitHubReleasesError.notFound
            case 403, 429: throw GitHubReleasesError.rateLimited
            case 200: break
            default: throw GitHubReleasesError.httpError(http.statusCode)
            }
            let batch = try JSONDecoder().decode([PublicRepository].self, from: data)
            entries += batch
            guard batch.count == 100 else { break }
            page += 1
        }

        // Cache only negative probes locally. A push or a channel change invalidates them.
        let key = "folio.probes.v1.\(login).\(includePreReleases)"
        let previous = cache.dictionary(forKey: key) as? [String: Date] ?? [:]
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        var negatives = previous.filter { $0.value > cutoff }
        defer { if negatives != previous { cache.set(negatives, forKey: key) } }
        var seen = excluding
        var remaining = budget
        var result = PublicDiscoveryResult()
        for item in entries.sorted(by: { $0.priority > $1.priority }) {
            try Task.checkCancellation()
            guard item.disabled != true, item.owner.login.lowercased() == login,
                  let slug = RepoSlug.parse("\(login)/\(item.name)"), slug.repo == item.name,
                  seen.insert(slug.normalizedKey).inserted else { continue }
            let stamp = "\(item.name):\(item.pushed_at ?? "")"
            guard negatives[stamp] == nil else { continue }
            guard remaining > 0 else {
                result.incomplete = true
                break
            }
            remaining -= 1
            do {
                let release = try await fetchLatestRelease(
                    owner: login, repo: item.name, includePreReleases: includePreReleases,
                    eTag: nil, token: credential, requireMacHint: true
                )
                guard release.macAsset != nil, release.tagName != nil else {
                    negatives[stamp] = Date()
                    continue
                }
                var repo = TrackedRepo(owner: login, repo: item.name)
                repo.sourceAccount = login
                repo.apply(release)
                result.repos.append(repo)
            } catch GitHubReleasesError.notFound {
                negatives[stamp] = Date()
            } catch GitHubReleasesError.rateLimited {
                result.incomplete = true
                break
            } catch {
                if result.repos.isEmpty { throw error }
                result.incomplete = true
                break
            }
        }
        return result
    }
}

extension TrackedRepo {
    mutating func apply(_ result: ReleaseFetchResult) {
        lastCheckedAt = Date()
        lastError = nil
        if let tag = result.eTag { eTag = tag }
        guard !result.notModified else { return }
        latestTag = result.tagName
        latestVersion = result.version
        latestReleaseNotes = result.releaseNotes
        latestPublishedAt = result.publishedAt
        latestHTMLURL = result.htmlURL
        latestAsset = result.macAsset
        checksumAsset = result.checksumAsset
    }
}
