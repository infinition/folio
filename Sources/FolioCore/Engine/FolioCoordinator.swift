import AppKit
import Combine
import Darwin
import Foundation
import ServiceManagement

public enum FolioTab: String, CaseIterable, Sendable {
    case library
    case discover
    case permissions
    case settings
}

public enum LibraryFilter: String, CaseIterable, Sendable {
    case all
    case updates
    case installed
}

public struct FolioBanner: Equatable, Sendable {
    public let text: String
    public let isError: Bool

    public init(text: String, isError: Bool = false) {
        self.text = text
        self.isError = isError
    }
}

@MainActor
public final class FolioCoordinator: ObservableObject {
    public static let shared = FolioCoordinator()

    @Published public var settings: FolioSettings
    @Published public var selectedTab: FolioTab = .library
    @Published public var libraryFilter: LibraryFilter = .all
    @Published public private(set) var repos: [TrackedRepo] = []
    @Published public private(set) var runningAppSnapshot: RunningAppSnapshot = .empty
    @Published public private(set) var terminatingRepoIDs: Set<String> = []
    @Published public private(set) var discoveredRepos: [DiscoveredGitHubRepo] = []
    @Published public private(set) var activeInstallStageByRepo: [String: InstallStage] = [:]
    @Published public private(set) var isCheckingUpdates: Bool = false
    @Published public private(set) var scanningAccounts: Set<String> = []
    private var accountScans: [String: Task<PublicDiscoveryResult, Error>] = [:]
    @Published public private(set) var isDiscovering: Bool = false
    @Published public private(set) var authSource: AuthSource = .none
    @Published public private(set) var viewerLogin: String = ""
    @Published public private(set) var lastCheckedAt: Date?
    @Published public private(set) var selfFootprintBytes: UInt64 = 0
    @Published public var statusBanner: FolioBanner?
    @Published public var authBanner: FolioBanner?
    @Published public private(set) var permissionApps: [AppPrivacyPermission] = []
    @Published public private(set) var isPermissionsDatabaseReadable: Bool = true
    @Published public private(set) var isLoadingPermissions: Bool = false
    @Published public private(set) var resettingPermissionKeys: Set<String> = []
    @Published public var permissionsBanner: FolioBanner?

    private let settingsStore: SettingsStore
    private let libraryStore: LibraryStore
    private let tokenStore: KeychainTokenStore
    private let releasesService: GitHubReleasesService
    private let installerService: AppInstallerService
    private let appScanner: LocalAppScanner
    private let runningAppController: any RunningAppControlling
    private let permissionService: PrivacyPermissionService
    private let powerMonitor: PowerStateMonitor
    private let isDemoMode: Bool

    private var statusBarController: FolioStatusBarController?
    private var checkTimer: DispatchSourceTimer?
    private var popoverRefreshTimer: DispatchSourceTimer?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var runningAppsKVO: NSKeyValueObservation?
    private var isStarted = false
    private var isPopoverOpen = false

    public init(
        settingsStore: SettingsStore = SettingsStore(),
        libraryStore: LibraryStore = LibraryStore(),
        tokenStore: KeychainTokenStore = KeychainTokenStore(),
        releasesService: GitHubReleasesService = GitHubReleasesService(),
        installerService: AppInstallerService = AppInstallerService(),
        appScanner: LocalAppScanner = LocalAppScanner(),
        runningAppController: any RunningAppControlling = WorkspaceRunningAppController(),
        permissionService: PrivacyPermissionService = PrivacyPermissionService(),
        isDemoMode: Bool = false
    ) {
        self.settingsStore = settingsStore
        self.libraryStore = libraryStore
        self.tokenStore = tokenStore
        self.releasesService = releasesService
        self.installerService = installerService
        self.appScanner = appScanner
        self.runningAppController = runningAppController
        self.permissionService = permissionService
        self.powerMonitor = PowerStateMonitor()
        self.isDemoMode = isDemoMode

        let loadedSettings = settingsStore.load()
        self.settings = loadedSettings
        self.repos = isDemoMode ? [] : libraryStore.load().filter { repo in
            guard let source = repo.sourceAccount else { return true }
            return loadedSettings.activeAccounts.contains(source) && !loadedSettings.excludedRepoIDs.contains(repo.id)
        }

        if !isDemoMode {
            L10n.shared.setLanguage(loadedSettings.language)
        }
    }

    public var updatesAvailableCount: Int {
        repos.filter(\.hasUpdate).count
    }

    public func start() {
        guard !isStarted, !isDemoMode else { return }
        isStarted = true

        syncLaunchAtLoginStateFromSystem()
        refreshRunningApps()
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(workspaceCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshRunningApps() }
            })
        }
        // KVO on runningApplications also fires for LSUIElement / accessory menu-bar apps,
        // whereas NSWorkspace launch/terminate notifications only fire for regular apps.
        runningAppsKVO = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.refreshRunningApps() }
        }

        powerMonitor.onPauseStateChanged = { [weak self] paused in
            guard let self else { return }
            if paused {
                self.stopCheckTimer()
            } else {
                self.restartCheckTimer()
            }
        }
        powerMonitor.start()

        statusBarController = FolioStatusBarController(coordinator: self)
        statusBarController?.install()

        rescanLocalApps()
        refreshFootprint()
        restartCheckTimer()

        Task {
            await self.resolveAuthState()
            if !self.repos.isEmpty || !self.settings.activeAccounts.isEmpty {
                await self.checkAllUpdates()
            }
        }
    }

    public func shutdown() {
        stopCheckTimer()
        stopPopoverRefreshTimer()
        powerMonitor.stop()
        runningAppsKVO?.invalidate()
        runningAppsKVO = nil
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()
        statusBarController?.uninstall()
        statusBarController = nil
        isStarted = false
    }

    public func setPopoverOpen(_ open: Bool) {
        guard isPopoverOpen != open else { return }
        isPopoverOpen = open
        if open {
            rescanLocalApps()
            refreshFootprint()
            startPopoverRefreshTimer()
        } else {
            stopPopoverRefreshTimer()
            // Release discovered and permission lists when popover closes to keep resting footprint minimal.
            discoveredRepos = []
            permissionApps = []
            permissionsBanner = nil
        }
    }

    // MARK: - Local App Detection

    public func rescanLocalApps() {
        guard !isDemoMode else { return }
        refreshRunningApps()
        let installed = appScanner.scanInstalledApps()
        var changed = false
        var updated = repos

        for idx in updated.indices {
            if let match = appScanner.matchRepo(updated[idx], against: installed) {
                if updated[idx].installedAppPath != match.path
                    || updated[idx].installedVersion != match.version
                    || updated[idx].installedBundleID != match.bundleIdentifier {
                    updated[idx].installedAppPath = match.path
                    updated[idx].installedVersion = match.version
                    updated[idx].installedBundleID = match.bundleIdentifier
                    if updated[idx].displayName.lowercased() == updated[idx].repo.lowercased() {
                        updated[idx].displayName = match.name
                    }
                    changed = true
                }
            } else if updated[idx].installedAppPath != nil {
                updated[idx].installedAppPath = nil
                updated[idx].installedVersion = nil
                changed = true
            }
        }

        if changed {
            repos = sortRepos(updated)
            libraryStore.save(repos)
        }
        statusBarController?.updateAppearance()
    }

    public func isRunning(_ repo: TrackedRepo) -> Bool {
        runningAppSnapshot.isRunning(repo)
    }

    public func refreshRunningApps() {
        let snapshot = RunningAppSnapshot(processes: runningAppController.currentRunningProcesses())
        if runningAppSnapshot != snapshot {
            runningAppSnapshot = snapshot
        }
    }

    // MARK: - Library Management

    public func addRepo(rawInput: String) async {
        guard !isDemoMode else { return }
        if let account = GitHubAccount.parse(rawInput) {
            await syncAccount(account, explicit: true, token: await resolveTokenOffMain())
            return
        }
        guard let slug = RepoSlug.parse(rawInput) else {
            statusBanner = FolioBanner(text: L10n.shared.t("library.invalid_repo"), isError: true)
            return
        }

        if repos.contains(where: { $0.id == slug.normalizedKey }) {
            statusBanner = FolioBanner(text: L10n.shared.t("library.already_tracked", ["repo": slug.fullName]))
            return
        }

        statusBanner = nil
        var newRepo = TrackedRepo(owner: slug.owner, repo: slug.repo)
        let installed = appScanner.scanInstalledApps()
        if let match = appScanner.matchRepo(newRepo, against: installed) {
            newRepo.installedAppPath = match.path
            newRepo.installedVersion = match.version
            newRepo.installedBundleID = match.bundleIdentifier
            newRepo.displayName = match.name
        }

        let token = await resolveTokenOffMain()
        do {
            let fetched = try await releasesService.fetchLatestRelease(
                owner: slug.owner,
                repo: slug.repo,
                includePreReleases: settings.includePreReleases,
                eTag: nil,
                token: token
            )
            guard !repos.contains(where: { $0.id == slug.normalizedKey }) else { return }
            newRepo.apply(fetched)
            settings.excludedRepoIDs.remove(newRepo.id)
            settingsStore.save(settings)
            // Re-match local app now that asset filename hint is available
            if newRepo.installedAppPath == nil, let match = appScanner.matchRepo(newRepo, against: installed) {
                newRepo.installedAppPath = match.path
                newRepo.installedVersion = match.version
                newRepo.installedBundleID = match.bundleIdentifier
                newRepo.displayName = match.name
            }
            repos = sortRepos(repos + [newRepo])
            libraryStore.save(repos)
            statusBarController?.updateAppearance()
            statusBanner = FolioBanner(text: L10n.shared.t("library.added", ["repo": slug.fullName]))
        } catch {
            statusBanner = FolioBanner(
                text: L10n.shared.t("library.add_failed", ["repo": slug.fullName, "error": L10n.shared.message(for: error)]),
                isError: true
            )
        }
    }

    public func addDiscoveredRepo(_ item: DiscoveredGitHubRepo, installImmediately: Bool = false) async {
        guard !isDemoMode else { return }
        if !repos.contains(where: { $0.id == item.id }) {
            var entry = TrackedRepo(
                owner: item.owner,
                repo: item.repo,
                displayName: item.repo,
                latestVersion: VersionComparator.normalize(item.latestTag),
                latestTag: item.latestTag,
                latestReleaseNotes: item.releaseNotes,
                latestPublishedAt: item.publishedAt,
                latestHTMLURL: item.htmlURL,
                latestAsset: item.asset,
                checksumAsset: item.checksumAsset,
                lastCheckedAt: Date()
            )
            let installed = appScanner.scanInstalledApps()
            if let match = appScanner.matchRepo(entry, against: installed) {
                entry.installedAppPath = match.path
                entry.installedVersion = match.version
                entry.installedBundleID = match.bundleIdentifier
                entry.displayName = match.name
            }
            repos = sortRepos(repos + [entry])
            libraryStore.save(repos)
            statusBarController?.updateAppearance()
        }

        if installImmediately, let tracked = repos.first(where: { $0.id == item.id }) {
            selectedTab = .library
            await installOrUpdate(tracked)
        }
    }

    public func removeRepo(_ repo: TrackedRepo) {
        if settings.activeAccounts.contains(repo.owner.lowercased()) {
            settings.excludedRepoIDs.insert(repo.id)
            settingsStore.save(settings)
        }
        repos.removeAll { $0.id == repo.id }
        if !isDemoMode { libraryStore.save(repos) }
        statusBarController?.updateAppearance()
    }

    private func syncAccount(_ account: String, explicit: Bool, token: String?) async {
        guard !isDemoMode, !scanningAccounts.contains(account) else { return }
        scanningAccounts.insert(account)
        defer {
            scanningAccounts.remove(account)
            accountScans.removeValue(forKey: account)
        }
        let pre = settings.includePreReleases
        let excluded = Set(repos.map(\.id)).union(settings.excludedRepoIDs)
        let task = Task { [releasesService] in
            try await releasesService.discoverPublicApps(
                account: account, excluding: excluded, includePreReleases: pre,
                token: token, budget: explicit ? (token == nil ? 45 : 150) : 28
            )
        }
        accountScans[account] = task
        do {
            let result = try await task.value
            guard !task.isCancelled, pre == settings.includePreReleases else { return }
            if explicit {
                if account == GitHubAccount.builtIn {
                    settings.includeInfinition = true
                } else if !settings.followedAccounts.contains(account) {
                    settings.followedAccounts.append(account)
                    settings.followedAccounts.sort()
                }
                settingsStore.save(settings)
                libraryFilter = .all
                selectedTab = .library
            }
            guard settings.activeAccounts.contains(account) else { return }
            let installed = appScanner.scanInstalledApps()
            var seen = Set(repos.map(\.id)).union(settings.excludedRepoIDs)
            var additions = [TrackedRepo]()
            for var entry in result.repos where seen.insert(entry.id).inserted {
                entry.matchLocalApp(in: installed, scanner: appScanner)
                additions.append(entry)
            }
            if !additions.isEmpty {
                repos = sortRepos(repos + additions)
                libraryStore.save(repos)
                statusBarController?.updateAppearance()
            }
            if explicit || (result.incomplete && additions.isEmpty && repos.isEmpty) {
                let key = result.incomplete ? "account.partial" : "account.added"
                statusBanner = FolioBanner(text: L10n.shared.t(key, [
                    "name": account, "count": additions.count.formatted(.number.locale(L10n.shared.currentLocale))
                ]))
            }
        } catch {
            guard !task.isCancelled else { return }
            statusBanner = FolioBanner(text: L10n.shared.t("account.error", [
                "name": account, "error": L10n.shared.message(for: error)
            ]), isError: true)
        }
    }

    public func checkAllUpdates() async {
        guard !isDemoMode, !isCheckingUpdates else { return }
        isCheckingUpdates = true
        let initialChannel = settings.includePreReleases
        defer {
            isCheckingUpdates = false
            if initialChannel != settings.includePreReleases { Task { await self.checkAllUpdates() } }
        }
        statusBanner = nil
        rescanLocalApps()
        let token = await resolveTokenOffMain()
        let includePre = settings.includePreReleases

        // Merge into the live library so removing a source during a check stays effective.
        let oldestFirst = repos.sorted {
            ($0.lastCheckedAt ?? .distantPast) < ($1.lastCheckedAt ?? .distantPast)
        }
        for repo in oldestFirst {
            guard includePre == settings.includePreReleases else { return }
            guard repos.contains(where: { $0.id == repo.id }) else { continue }
            do {
                let result = try await releasesService.fetchLatestRelease(
                    owner: repo.owner, repo: repo.repo, includePreReleases: includePre,
                    eTag: repo.eTag, token: token, requireMacHint: repo.sourceAccount != nil
                )
                if includePre == settings.includePreReleases, let idx = repos.firstIndex(where: { $0.id == repo.id }) {
                    repos[idx].apply(result)
                }
            } catch GitHubReleasesError.rateLimited {
                statusBanner = FolioBanner(text: L10n.shared.t("github.quota"), isError: true)
                repos = sortRepos(repos)
                libraryStore.save(repos)
                statusBarController?.updateAppearance()
                return
            } catch {
                if let idx = repos.firstIndex(where: { $0.id == repo.id }) {
                    repos[idx].lastError = L10n.shared.message(for: error)
                    repos[idx].lastCheckedAt = Date()
                }
            }
        }
        repos = sortRepos(repos)
        libraryStore.save(repos)
        statusBarController?.updateAppearance()
        let accounts = settings.activeAccounts
        for account in accounts {
            guard settings.activeAccounts.contains(account) else { continue }
            await syncAccount(account, explicit: false, token: token)
        }
        lastCheckedAt = Date()
        refreshFootprint()
    }

    public func discoverMyGitHubApps() async {
        guard !isDemoMode, !isDiscovering else { return }
        isDiscovering = true
        statusBanner = nil

        let cred = await Task.detached(priority: .userInitiated) { [tokenStore] in
            tokenStore.resolveCredential()
        }.value

        guard let cred else {
            authSource = .none
            isDiscovering = false
            statusBanner = FolioBanner(text: L10n.shared.t("discover.auth_needed"), isError: true)
            return
        }

        authSource = cred.source
        let installed = appScanner.scanInstalledApps()
        do {
            let result = try await releasesService.discoverUserMacOSRepos(token: cred.token, installedApps: installed)
            viewerLogin = result.viewerLogin
            discoveredRepos = result.repos
        } catch {
            statusBanner = FolioBanner(
                text: L10n.shared.t("discover.error", ["error": L10n.shared.message(for: error)]),
                isError: true
            )
        }

        isDiscovering = false
    }

    // MARK: - Privacy Permissions

    public func refreshPermissions() {
        guard !isDemoMode, isPopoverOpen, !isLoadingPermissions else { return }
        isLoadingPermissions = true
        let service = permissionService
        Task { @MainActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                service.loadApps()
            }.value
            guard let self else { return }
            let enriched = outcome.apps.map { self.enrichPermissionApp($0) }
            self.permissionApps = enriched.sorted {
                $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending
            }
            self.isPermissionsDatabaseReadable = outcome.isDatabaseReadable
            self.isLoadingPermissions = false
        }
    }

    public func resetPermissions(for app: AppPrivacyPermission, category: PrivacyPermissionCategory? = nil) {
        guard !isDemoMode else { return }
        let key = "\(app.bundleID)|\(category?.id ?? "All")"
        runPermissionReset(bundleID: app.bundleID, appName: app.appName, category: category, key: key)
    }

    public func resetPermissionsManually(bundleID: String) {
        guard !isDemoMode else { return }
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PrivacyPermissionService.isValidBundleIdentifier(trimmed) else {
            permissionsBanner = FolioBanner(text: L10n.shared.t("permissions.invalid_bundle"), isError: true)
            return
        }
        runPermissionReset(
            bundleID: trimmed,
            appName: permissionAppName(forBundleID: trimmed) ?? trimmed,
            category: nil,
            key: "\(trimmed)|All"
        )
    }

    public func openFullDiskAccessSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }

    private func runPermissionReset(
        bundleID: String,
        appName: String,
        category: PrivacyPermissionCategory?,
        key: String
    ) {
        guard !resettingPermissionKeys.contains(key) else { return }
        resettingPermissionKeys.insert(key)
        permissionsBanner = nil
        let service = permissionService
        let tccutilService = category?.tccutilService
        Task { @MainActor [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                service.reset(service: tccutilService, bundleID: bundleID)
            }.value
            guard let self else { return }
            self.resettingPermissionKeys.remove(key)
            if outcome.succeeded {
                if let category {
                    self.permissionsBanner = FolioBanner(text: L10n.shared.t("permissions.reset_category_done", [
                        "app": appName,
                        "category": category.title(L10n.shared)
                    ]))
                } else {
                    self.permissionsBanner = FolioBanner(text: L10n.shared.t("permissions.reset_all_done", [
                        "app": appName
                    ]))
                }
                if self.isPopoverOpen {
                    self.refreshPermissions()
                }
            } else {
                self.permissionsBanner = FolioBanner(text: L10n.shared.t("permissions.reset_failed", [
                    "app": appName,
                    "error": outcome.message
                ]), isError: true)
            }
        }
    }

    private func enrichPermissionApp(_ app: AppPrivacyPermission) -> AppPrivacyPermission {
        var enriched = app
        if let name = permissionAppName(forBundleID: app.bundleID) {
            enriched.appName = name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
            enriched.appPath = url.path
        } else if let tracked = repos.first(where: {
            $0.installedBundleID?.caseInsensitiveCompare(app.bundleID) == .orderedSame
        }) {
            enriched.appPath = tracked.installedAppPath
            if !tracked.displayName.isEmpty {
                enriched.appName = tracked.displayName
            }
        }
        return enriched
    }

    private func permissionAppName(forBundleID bundleID: String) -> String? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            if let info = appScanner.readAppInfo(at: url), !info.name.isEmpty {
                return info.name
            }
            return url.deletingPathExtension().lastPathComponent
        }
        if let tracked = repos.first(where: {
            $0.installedBundleID?.caseInsensitiveCompare(bundleID) == .orderedSame
        }) {
            return tracked.displayName
        }
        return nil
    }

    // MARK: - One-Click Install & Update

    public var updatingFolio: Bool { activeInstallStageByRepo[GitHubAccount.folioID] != nil }

    public func installOrUpdate(_ repo: TrackedRepo) async {
        guard !isDemoMode, !updatingFolio, activeInstallStageByRepo[repo.id] == nil,
              !repo.isFolio || activeInstallStageByRepo.isEmpty else { return }
        guard let asset = repo.latestAsset else {
            statusBanner = FolioBanner(text: L10n.shared.t("install.no_asset", ["repo": repo.displayName]), isError: true)
            return
        }

        statusBanner = nil
        activeInstallStageByRepo[repo.id] = .downloading
        let token = await resolveTokenOffMain()
        let repoID = repo.id

        do {
            let outcome = try await installerService.install(
                asset: asset,
                checksumAsset: repo.checksumAsset,
                token: token,
                verifyChecksums: settings.verifyChecksums,
                clearQuarantine: settings.clearQuarantineOnInstall,
                relaunchIfRunning: settings.relaunchRunningAppOnUpdate,
                repositoryID: repo.id, releaseTag: repo.latestTag
            ) { [weak self] stage in
                Task { @MainActor in
                    guard let self, self.activeInstallStageByRepo[repoID] != nil else { return }
                    self.activeInstallStageByRepo[repoID] = stage
                }
            }

            if let idx = repos.firstIndex(where: { $0.id == repoID }) {
                repos[idx].installedAppPath = outcome.installedAppPath
                repos[idx].installedBundleID = outcome.bundleIdentifier
                repos[idx].installedVersion = outcome.installedVersion
                repos[idx].displayName = outcome.appName
                repos[idx].expectedAppName = outcome.appName
                repos[idx].lastError = nil
                repos = sortRepos(repos)
                libraryStore.save(repos)
            }

            activeInstallStageByRepo.removeValue(forKey: repoID)
            if repo.isFolio {
                NSApp.terminate(nil)
                return
            }
            statusBarController?.updateAppearance()
            statusBanner = FolioBanner(
                text: L10n.shared.t("install.success", [
                    "name": outcome.appName,
                    "version": outcome.installedVersion
                ])
            )
        } catch {
            activeInstallStageByRepo.removeValue(forKey: repoID)
            statusBanner = FolioBanner(
                text: L10n.shared.t("install.failed", [
                    "name": repo.displayName,
                    "error": L10n.shared.message(for: error)
                ]),
                isError: true
            )
        }
    }

    public func installAllUpdates() async {
        let pending = Self.updateOrder(repos)
        for repo in pending {
            await installOrUpdate(repo)
        }
    }

    static func updateOrder(_ repos: [TrackedRepo]) -> [TrackedRepo] {
        let pending = repos.filter(\.hasUpdate)
        return pending.filter { !$0.isFolio } + pending.filter(\.isFolio)
    }

    // MARK: - App Actions

    public func openInstalledApp(_ repo: TrackedRepo) {
        guard let path = repo.installedAppPath, FileManager.default.fileExists(atPath: path) else { return }
        let url = URL(fileURLWithPath: path)
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.runningAppController.openApplication(at: url)
            self.refreshRunningApps()
            try? await Task.sleep(nanoseconds: 400_000_000)
            self.refreshRunningApps()
        }
    }

    public func closeInstalledApp(_ repo: TrackedRepo) {
        guard !repo.isFolio, repo.installedBundleID != FolioUpdate.bundleID, !terminatingRepoIDs.contains(repo.id) else { return }
        terminatingRepoIDs.insert(repo.id)
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.terminatingRepoIDs.remove(repo.id)
                self.refreshRunningApps()
            }
            _ = await self.runningAppController.terminateMatchingApps(for: repo)
            self.refreshRunningApps()
            try? await Task.sleep(nanoseconds: 200_000_000)
            self.refreshRunningApps()
        }
    }

    public func revealInFinder(_ repo: TrackedRepo) {
        guard let path = repo.installedAppPath, FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    public func openReleasePage(_ repo: TrackedRepo) {
        let fallback = "https://github.com/\(repo.owner)/\(repo.repo)/releases"
        if let url = URL(string: repo.latestHTMLURL ?? fallback) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Auth Management

    public func saveKeychainToken(_ token: String) {
        guard tokenStore.saveKeychainToken(token) else { return }
        authBanner = FolioBanner(text: L10n.shared.t("auth.token_saved"))
        Task { await self.resolveAuthState() }
    }

    public func clearKeychainToken() {
        tokenStore.deleteKeychainToken()
        authBanner = FolioBanner(text: L10n.shared.t("auth.token_cleared"))
        Task { await self.resolveAuthState() }
    }

    public func detectGHCLI() {
        Task {
            let found = await Task.detached(priority: .userInitiated) { [tokenStore] in
                tokenStore.readGHCLIToken() != nil
            }.value
            if found {
                self.authBanner = FolioBanner(text: L10n.shared.t("auth.gh_found"))
                await self.resolveAuthState()
            } else {
                self.authBanner = FolioBanner(text: L10n.shared.t("auth.gh_not_found"), isError: true)
            }
        }
    }

    private func resolveAuthState() async {
        let cred = await Task.detached(priority: .userInitiated) { [tokenStore] in
            tokenStore.resolveCredential()
        }.value

        guard let cred else {
            authSource = .none
            viewerLogin = ""
            return
        }
        authSource = cred.source
        if let login = try? await releasesService.fetchViewerLogin(token: cred.token) {
            viewerLogin = login
        }
    }

    private func resolveTokenOffMain() async -> String? {
        await Task.detached(priority: .userInitiated) { [tokenStore] in
            tokenStore.resolveCredential()?.token
        }.value
    }

    // MARK: - Settings

    public func updateSettings(_ mutate: (inout FolioSettings) -> Void) {
        var next = settings
        mutate(&next)

        let intervalChanged = next.checkIntervalHours != settings.checkIntervalHours
        let languageChanged = next.language != settings.language
        let loginChanged = next.launchAtLogin != settings.launchAtLogin
        let preReleaseChanged = next.includePreReleases != settings.includePreReleases

        let removed = Set(settings.activeAccounts).subtracting(next.activeAccounts)
        let added = Set(next.activeAccounts).subtracting(settings.activeAccounts)
        settings = next
        settingsStore.save(next)
        if !removed.isEmpty {
            for account in removed { accountScans[account]?.cancel() }
            repos.removeAll { repo in repo.sourceAccount.map(removed.contains) ?? false }
            if !isDemoMode { libraryStore.save(repos) }
            statusBarController?.updateAppearance()
        }
        for account in added {
            Task {
                let token = await resolveTokenOffMain()
                guard settings.activeAccounts.contains(account) else { return }
                await syncAccount(account, explicit: false, token: token)
            }
        }

        if languageChanged {
            L10n.shared.setLanguage(next.language)
        }
        if loginChanged {
            applyLaunchAtLogin(next.launchAtLogin)
        }
        if intervalChanged && isStarted && !powerMonitor.shouldPause {
            restartCheckTimer()
        }
        if preReleaseChanged {
            // Clear cached ETags when switching pre-release channel
            repos = repos.map { var r = $0; r.eTag = nil; return r }
            libraryStore.save(repos)
            Task { await self.checkAllUpdates() }
        }
    }

    public func quitApplication() {
        guard !updatingFolio else { return }
        NSApp.terminate(nil)
    }

    // MARK: - Helpers

    private func sortRepos(_ list: [TrackedRepo]) -> [TrackedRepo] {
        list.sorted { lhs, rhs in
            if lhs.hasUpdate != rhs.hasUpdate { return lhs.hasUpdate }
            let lhsInstalled = lhs.installedAppPath != nil
            let rhsInstalled = rhs.installedAppPath != nil
            if lhsInstalled != rhsInstalled { return lhsInstalled }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    private func refreshFootprint() {
        guard !isDemoMode else { return }
        var rusage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &rusage) { ptr -> Int32 in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rusagePtr in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, rusagePtr)
            }
        }
        if result == 0 {
            selfFootprintBytes = rusage.ri_phys_footprint
        }
    }

    private func restartCheckTimer() {
        stopCheckTimer()
        let hours = settings.checkIntervalHours
        guard hours > 0 else { return }
        let seconds = hours * 3600
        let leewaySeconds = min(1800, max(60, seconds / 10))

        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(
            deadline: .now() + .seconds(seconds),
            repeating: .seconds(seconds),
            leeway: .seconds(leewaySeconds)
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                await self?.checkAllUpdates()
            }
        }
        source.resume()
        checkTimer = source
    }

    private func stopCheckTimer() {
        checkTimer?.cancel()
        checkTimer = nil
    }

    private func startPopoverRefreshTimer() {
        stopPopoverRefreshTimer()
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + .milliseconds(1500), repeating: .milliseconds(1500), leeway: .milliseconds(250))
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.refreshRunningApps()
            }
        }
        source.resume()
        popoverRefreshTimer = source
    }

    private func stopPopoverRefreshTimer() {
        popoverRefreshTimer?.cancel()
        popoverRefreshTimer = nil
    }

    private func syncLaunchAtLoginStateFromSystem() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let enabled = SMAppService.mainApp.status == .enabled
        if settings.launchAtLogin != enabled {
            settings.launchAtLogin = enabled
            settingsStore.save(settings)
        }
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            let actual = SMAppService.mainApp.status == .enabled
            if settings.launchAtLogin != actual {
                settings.launchAtLogin = actual
                settingsStore.save(settings)
            }
        }
    }

    // MARK: - Clean Synthetic Demo Fixture (Zero Personal Data / Zero Tokens)

    public static func makeDemoCoordinator(tab: FolioTab = .library) -> FolioCoordinator {
        let suite = "com.infinition.Folio.demo.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let store = SettingsStore(defaults: defaults, storageKey: "demo")
        let coord = FolioCoordinator(settingsStore: store, isDemoMode: true)
        coord.selectedTab = tab
        coord.authSource = .ghCLI
        coord.viewerLogin = "devuser"
        coord.lastCheckedAt = Date().addingTimeInterval(-300)
        coord.selfFootprintBytes = 15 * 1_048_576

        let now = Date()
        coord.repos = [
            TrackedRepo(
                owner: "devuser",
                repo: "Headroom",
                displayName: "Headroom",
                installedAppPath: "/Applications/Headroom.app",
                installedVersion: "1.0.1",
                latestVersion: "1.1.0",
                latestTag: "v1.1.0",
                latestReleaseNotes: "Adds one-click Game Mode and compact vertical memory gauge.",
                latestPublishedAt: now.addingTimeInterval(-3600),
                latestHTMLURL: "https://github.com/devuser/Headroom/releases/tag/v1.1.0",
                latestAsset: ReleaseAssetInfo(name: "Headroom-1.1.0-macos-arm64.zip", downloadURL: "https://example.com/headroom.zip", sizeBytes: 4_200_000, kind: .zip),
                checksumAsset: ReleaseAssetInfo(name: "checksums-sha256.txt", downloadURL: "https://example.com/sums.txt", sizeBytes: 256, kind: .checksums)
            ),
            TrackedRepo(
                owner: "devuser",
                repo: "TuckBar",
                displayName: "TuckBar",
                installedAppPath: "/Applications/TuckBar.app",
                installedVersion: "1.1.0",
                latestVersion: "1.1.0",
                latestTag: "v1.1.0",
                latestPublishedAt: now.addingTimeInterval(-86_400),
                latestHTMLURL: "https://github.com/devuser/TuckBar/releases/tag/v1.1.0",
                latestAsset: ReleaseAssetInfo(name: "TuckBar-1.1.0-macos-arm64.zip", downloadURL: "https://example.com/tuckbar.zip", sizeBytes: 2_800_000, kind: .zip)
            ),
            TrackedRepo(
                owner: "devuser",
                repo: "Nook",
                displayName: "Nook",
                installedAppPath: "/Applications/Nook.app",
                installedVersion: "1.0.0",
                latestVersion: "1.0.1",
                latestTag: "v1.0.1",
                latestReleaseNotes: "Adds individual and global repository folder collapse controls.",
                latestPublishedAt: now.addingTimeInterval(-7200),
                latestHTMLURL: "https://github.com/devuser/Nook/releases/tag/v1.0.1",
                latestAsset: ReleaseAssetInfo(name: "Nook-1.0.1-macos-arm64.dmg", downloadURL: "https://example.com/nook.dmg", sizeBytes: 3_500_000, kind: .dmg)
            ),
            TrackedRepo(
                owner: "community",
                repo: "QuickClip",
                displayName: "QuickClip",
                installedAppPath: nil,
                installedVersion: nil,
                latestVersion: "2.3.0",
                latestTag: "v2.3.0",
                latestPublishedAt: now.addingTimeInterval(-172_800),
                latestHTMLURL: "https://github.com/community/QuickClip/releases/tag/v2.3.0",
                latestAsset: ReleaseAssetInfo(name: "QuickClip-2.3.0-universal.dmg", downloadURL: "https://example.com/quickclip.dmg", sizeBytes: 6_100_000, kind: .dmg)
            )
        ]

        coord.discoveredRepos = [
            DiscoveredGitHubRepo(
                owner: "devuser",
                repo: "Headroom",
                description: "Apple Silicon unified memory and VRAM monitor",
                latestTag: "v1.1.0",
                asset: ReleaseAssetInfo(name: "Headroom-1.1.0-macos-arm64.zip", downloadURL: "https://example.com/headroom.zip", sizeBytes: 4_200_000, kind: .zip),
                checksumAsset: nil,
                publishedAt: now.addingTimeInterval(-3600),
                htmlURL: "https://github.com/devuser/Headroom/releases/tag/v1.1.0",
                releaseNotes: nil,
                isInstalledLocally: true,
                installedVersion: "1.0.1"
            ),
            DiscoveredGitHubRepo(
                owner: "devuser",
                repo: "LiveFrame",
                description: "Hover video preview utility for macOS",
                latestTag: "v1.2.0",
                asset: ReleaseAssetInfo(name: "LiveFrame-1.2.0-macos-arm64.dmg", downloadURL: "https://example.com/liveframe.dmg", sizeBytes: 5_100_000, kind: .dmg),
                checksumAsset: nil,
                publishedAt: now.addingTimeInterval(-43_200),
                htmlURL: "https://github.com/devuser/LiveFrame/releases/tag/v1.2.0",
                releaseNotes: nil,
                isInstalledLocally: true,
                installedVersion: "1.2.0"
            )
        ]

        func permissionCategory(_ service: String) -> PrivacyPermissionCategory {
            PrivacyPermissionCatalog.category(forService: "kTCCService\(service)")
        }
        coord.permissionApps = [
            AppPrivacyPermission(
                bundleID: "com.devuser.Headroom",
                appName: "Headroom",
                appPath: "/Applications/Headroom.app",
                categories: [
                    PrivacyCategoryGrant(category: permissionCategory("Accessibility"), granted: true),
                    PrivacyCategoryGrant(category: permissionCategory("ScreenCapture"), granted: false)
                ]
            ),
            AppPrivacyPermission(
                bundleID: "com.devuser.TuckBar",
                appName: "TuckBar",
                appPath: "/Applications/TuckBar.app",
                categories: [
                    PrivacyCategoryGrant(category: permissionCategory("Accessibility"), granted: true),
                    PrivacyCategoryGrant(category: permissionCategory("ListenEvent"), granted: true),
                    PrivacyCategoryGrant(category: permissionCategory("SystemPolicyAllFiles"), granted: true)
                ]
            ),
            AppPrivacyPermission(
                bundleID: "com.devuser.Nook",
                appName: "Nook",
                appPath: "/Applications/Nook.app",
                categories: [
                    PrivacyCategoryGrant(category: permissionCategory("ScreenCapture"), granted: true)
                ]
            ),
            AppPrivacyPermission(
                bundleID: "com.community.QuickClip",
                appName: "QuickClip",
                appPath: nil,
                categories: [
                    PrivacyCategoryGrant(category: permissionCategory("Camera"), granted: false),
                    PrivacyCategoryGrant(category: permissionCategory("Microphone"), granted: true),
                    PrivacyCategoryGrant(category: permissionCategory("Photos"), granted: true)
                ]
            )
        ]
        coord.isPermissionsDatabaseReadable = true

        return coord
    }
}
