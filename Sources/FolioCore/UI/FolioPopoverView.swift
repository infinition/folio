import AppKit
import SwiftUI

public struct FolioPopoverView: View {
    @ObservedObject var coordinator: FolioCoordinator
    @ObservedObject var l10n: L10n = .shared

    public init(coordinator: FolioCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.35)
            tabBar
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            Divider().opacity(0.30)

            if let banner = coordinator.statusBanner {
                BannerPill(banner: banner)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            Group {
                switch coordinator.selectedTab {
                case .library:
                    LibraryTabView(coordinator: coordinator, l10n: l10n)
                case .discover:
                    DiscoverTabView(coordinator: coordinator, l10n: l10n)
                case .permissions:
                    PermissionsTabView(coordinator: coordinator, l10n: l10n)
                case .settings:
                    SettingsTabView(coordinator: coordinator, l10n: l10n)
                }
            }
        }
        .frame(width: 448)
        .background(.ultraThinMaterial)
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.18))
                    .frame(width: 28, height: 28)
                Image(systemName: "books.vertical.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(l10n.t("app.name"))
                        .font(.system(size: 13.5, weight: .semibold))
                    if !coordinator.viewerLogin.isEmpty {
                        Text("@\(coordinator.viewerLogin)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(lastCheckSubtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            if coordinator.updatesAvailableCount > 0 {
                Button {
                    Task { await coordinator.installAllUpdates() }
                } label: {
                    Text(l10n.t("library.update_all_short", ["count": "\(coordinator.updatesAvailableCount)"]))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!coordinator.activeInstallStageByRepo.isEmpty)
            }

            Button {
                Task { await coordinator.checkAllUpdates() }
            } label: {
                if coordinator.isCheckingUpdates {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 24, height: 24)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 24, height: 24)
                }
            }
            .buttonStyle(.borderless)
            .disabled(coordinator.isCheckingUpdates)
            .help(l10n.t("app.check_updates"))

            Button {
                coordinator.quitApplication()
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .disabled(coordinator.updatingFolio)
            .help(l10n.t("app.quit"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var lastCheckSubtitle: String {
        if coordinator.isCheckingUpdates {
            return l10n.t("app.checking")
        }
        if let checked = coordinator.lastCheckedAt {
            let rel = l10n.formatRelativeDate(checked)
            if rel == l10n.t("app.updated_just_now") {
                return rel
            }
            return l10n.t("app.updated_relative", ["time": rel])
        }
        return l10n.t("app.updated_never")
    }

    private var tabBar: some View {
        HStack(spacing: 4) {
            tabButton(.library, icon: "square.grid.2x2", title: l10n.t("tab.library"), badge: coordinator.updatesAvailableCount)
            tabButton(.discover, icon: "sparkle.magnifyingglass", title: l10n.t("tab.discover"), badge: 0)
            tabButton(.permissions, icon: "lock.shield", title: l10n.t("tab.permissions"), badge: 0)
            tabButton(.settings, icon: "gearshape", title: l10n.t("tab.settings"), badge: 0)
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private func tabButton(_ tab: FolioTab, icon: String, title: String, badge: Int) -> some View {
        let selected = coordinator.selectedTab == tab
        return Button {
            coordinator.selectedTab = tab
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .medium))
                Text(title)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                if badge > 0 {
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color(red: 1.0, green: 0.23, blue: 0.19), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .padding(.horizontal, 4)
            .background(selected ? Color.primary.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Library Tab

private struct LibraryTabView: View {
    @ObservedObject var coordinator: FolioCoordinator
    @ObservedObject var l10n: L10n

    @State private var repoInput: String = ""
    @State private var isAdding: Bool = false

    private var filteredRepos: [TrackedRepo] {
        coordinator.repos.filter { repo in
            switch coordinator.libraryFilter {
            case .all: return true
            case .updates: return repo.hasUpdate
            case .installed: return repo.installedAppPath != nil
            }
        }
    }

    var body: some View {
        VStack(spacing: 9) {
            // Quick Add GitHub Repo Bar
            HStack(spacing: 6) {
                Image(systemName: "plus.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField(l10n.t("library.add_placeholder"), text: $repoInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .onSubmit { submitAdd() }

                Button {
                    submitAdd()
                } label: {
                    if isAdding {
                        ProgressView().controlSize(.mini)
                    } else {
                        Text(l10n.t("library.add_button"))
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isAdding || repoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

            if let account = coordinator.scanningAccounts.sorted().first {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(l10n.t("account.scanning", ["name": account]))
                        .font(.system(size: 11))
                        .lineLimit(1)
                }
            }

            // Filter Pills
            HStack(spacing: 6) {
                filterPill(.all, title: l10n.t("library.filter.all"))
                filterPill(
                    .updates,
                    title: coordinator.updatesAvailableCount > 0
                        ? "\(l10n.t("library.filter.updates")) (\(coordinator.updatesAvailableCount))"
                        : l10n.t("library.filter.updates")
                )
                filterPill(.installed, title: l10n.t("library.filter.installed"))
                Spacer()
                Text(l10n.plural("library.count", count: filteredRepos.count))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            if filteredRepos.isEmpty {
                emptyLibraryState
            } else {
                let listHeight = min(max(CGFloat(filteredRepos.count) * 76, 160), 346)
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 7) {
                        ForEach(filteredRepos) { repo in
                            RepoCardView(
                                repo: repo,
                                activeStage: coordinator.activeInstallStageByRepo[repo.id],
                                isRunning: coordinator.isRunning(repo),
                                isTerminating: coordinator.terminatingRepoIDs.contains(repo.id),
                                l10n: l10n,
                                onInstallOrUpdate: {
                                    Task { await coordinator.installOrUpdate(repo) }
                                },
                                onOpenApp: { coordinator.openInstalledApp(repo) },
                                onCloseApp: { coordinator.closeInstalledApp(repo) },
                                onRevealFinder: { coordinator.revealInFinder(repo) },
                                onOpenGitHub: { coordinator.openReleasePage(repo) },
                                onRemove: { coordinator.removeRepo(repo) }
                            )
                            .disabled(coordinator.updatingFolio || (repo.isFolio && !coordinator.activeInstallStageByRepo.isEmpty))
                        }
                    }
                    .padding(.trailing, 2)
                }
                .frame(height: listHeight)
            }
        }
        .padding(12)
    }

    private var emptyLibraryState: some View {
        VStack(spacing: 10) {
            Image(systemName: "books.vertical")
                .font(.system(size: 28))
                .foregroundStyle(.secondary.opacity(0.75))
            Text(
                coordinator.repos.isEmpty
                    ? l10n.t("library.empty_title")
                    : l10n.t("library.empty_filtered")
            )
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)

            if coordinator.repos.isEmpty {
                Button(l10n.t("library.empty_discover_cta")) {
                    coordinator.selectedTab = .discover
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .padding(.horizontal, 16)
    }

    private func filterPill(_ filter: LibraryFilter, title: String) -> some View {
        let selected = coordinator.libraryFilter == filter
        return Button {
            coordinator.libraryFilter = filter
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 8.5)
                .padding(.vertical, 3.5)
                .background(
                    selected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06),
                    in: Capsule()
                )
                .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.85))
        }
        .buttonStyle(.plain)
    }

    private func submitAdd() {
        let raw = repoInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !isAdding else { return }
        isAdding = true
        Task {
            await coordinator.addRepo(rawInput: raw)
            repoInput = ""
            isAdding = false
        }
    }
}

private struct RepoCardView: View {
    let repo: TrackedRepo
    let activeStage: InstallStage?
    let isRunning: Bool
    let isTerminating: Bool
    @ObservedObject var l10n: L10n
    let onInstallOrUpdate: () -> Void
    let onOpenApp: () -> Void
    let onCloseApp: () -> Void
    let onRevealFinder: () -> Void
    let onOpenGitHub: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                appIconView

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(repo.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                        statusBadge
                        if repo.installedAppPath != nil {
                            runningBadge
                        }
                    }

                    HStack(spacing: 6) {
                        Text(repo.fullName)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if let asset = repo.latestAsset, asset.sizeBytes > 0 {
                            Text("· \(l10n.formatBytesMB(asset.sizeBytes))")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }

                    versionLine
                }

                Spacer(minLength: 4)

                actionControls
            }

            if let stage = activeStage {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(stageLabel(stage))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                .padding(.top, 2)
            } else if let err = repo.lastError {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8.5)
        .background(
            (isHovered ? Color.primary.opacity(0.075) : Color.primary.opacity(0.04)),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(repo.hasUpdate ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07), lineWidth: 0.8)
        )
        .onHover { isHovered = $0 }
    }

    private var runningBadge: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(isRunning ? Color.green : Color.secondary.opacity(0.55))
                .frame(width: 5, height: 5)
            Text(l10n.t(isRunning ? "status.running" : "status.not_running"))
                .font(.system(size: 9, weight: .medium))
        }
        .foregroundStyle(isRunning ? Color.green : Color.secondary)
        .padding(.horizontal, 5.5)
        .padding(.vertical, 1.5)
        .background((isRunning ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var appIconView: some View {
        if let nsImage = LocalAppScanner.icon(forAppPath: repo.installedAppPath) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 34, height: 34)
                Image(systemName: "app.dashed")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch repo.status {
        case .updateAvailable:
            Text(l10n.t("status.update_badge"))
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(Color(red: 1.0, green: 0.23, blue: 0.19), in: Capsule())
        case .upToDate:
            Text(l10n.t("status.up_to_date"))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.green)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(Color.green.opacity(0.14), in: Capsule())
        case .notInstalled:
            Text(l10n.t("status.not_installed"))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(Color.primary.opacity(0.08), in: Capsule())
        case .noMacAsset:
            Text(l10n.t("status.no_mac_asset"))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.orange)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(Color.orange.opacity(0.14), in: Capsule())
        }
    }

    @ViewBuilder
    private var versionLine: some View {
        let localVer = repo.installedVersion.map { "v\($0)" }
        let remoteVer = repo.latestVersion.map { "v\($0)" }

        HStack(spacing: 4) {
            if let localVer, let remoteVer, repo.hasUpdate {
                Text("\(localVer) -> \(remoteVer)")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.accentColor)
            } else if let localVer {
                Text(localVer)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            } else if let remoteVer {
                Text(l10n.t("status.latest_only", ["version": remoteVer]))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var actionControls: some View {
        HStack(spacing: 5) {
            if activeStage == nil {
                switch repo.status {
                case .updateAvailable:
                    Button(l10n.t("action.update"), action: onInstallOrUpdate)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    if isRunning && !repo.isFolio {
                        Button(role: .destructive, action: onCloseApp) {
                            Image(systemName: "stop.circle.fill")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.small)
                        .disabled(isTerminating)
                        .help(l10n.t("action.close_app"))
                        .accessibilityLabel(l10n.t("action.close_app"))
                    }
                case .notInstalled:
                    Button(l10n.t("action.install"), action: onInstallOrUpdate)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                case .upToDate:
                    Button(l10n.t("action.open"), action: onOpenApp)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    if isRunning && !repo.isFolio {
                        Button(l10n.t("action.close"), role: .destructive, action: onCloseApp)
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .controlSize(.small)
                            .disabled(isTerminating)
                            .help(l10n.t("action.close_app"))
                            .accessibilityLabel(l10n.t("action.close_app"))
                    }
                case .noMacAsset:
                    Button(l10n.t("action.github"), action: onOpenGitHub)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }

            Menu {
                if repo.installedAppPath != nil {
                    Button(l10n.t("action.open"), action: onOpenApp)
                    if isRunning && !repo.isFolio {
                        Button(l10n.t("action.close_app"), role: .destructive, action: onCloseApp)
                            .disabled(isTerminating)
                    }
                    Button(l10n.t("action.reinstall"), action: onInstallOrUpdate)
                    Button(l10n.t("action.reveal_finder"), action: onRevealFinder)
                    Divider()
                }
                Button(l10n.t("action.open_release"), action: onOpenGitHub)
                Divider()
                Button(l10n.t("action.remove"), role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func stageLabel(_ stage: InstallStage) -> String {
        switch stage {
        case .downloading: return l10n.t("stage.downloading")
        case .verifyingChecksum: return l10n.t("stage.verifying")
        case .extracting: return l10n.t("stage.extracting")
        case .installing: return l10n.t("stage.installing")
        }
    }
}

// MARK: - Account Discovery

private struct DiscoverTabView: View {
    @ObservedObject var coordinator: FolioCoordinator
    @ObservedObject var l10n: L10n

    @State private var accountInput = ""
    @State private var adding = false

    private func follow() {
        guard let account = GitHubAccount.parse(accountInput), !adding else { return }
        adding = true
        Task {
            await coordinator.addRepo(rawInput: account)
            adding = false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.t("discover.title"))
                    .font(.system(size: 12.5, weight: .semibold))
                Text(l10n.t("discover.subtitle"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    TextField(l10n.t("account.placeholder"), text: $accountInput)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { follow() }
                    Button(l10n.t(adding ? "discover.scanning" : "account.follow"), action: follow)
                        .buttonStyle(.borderedProminent)
                        .disabled(adding || GitHubAccount.parse(accountInput) == nil)
                }
                .controlSize(.small)
                if coordinator.authSource != .none {
                    Button(l10n.t(coordinator.isDiscovering ? "discover.scanning" : "discover.scan_button")) {
                        Task { await coordinator.discoverMyGitHubApps() }
                    }
                    .buttonStyle(.link)
                    .controlSize(.small)
                    .disabled(coordinator.isDiscovering)
                }
            }
            .padding(10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

            if coordinator.discoveredRepos.isEmpty {
                AccountSettingsView(coordinator: coordinator, l10n: l10n)
                    .padding(10)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 6) {
                        ForEach(coordinator.discoveredRepos) { item in
                            let tracked = coordinator.repos.contains(where: { $0.id == item.id })
                            HStack(spacing: 9) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(item.repo)
                                            .font(.system(size: 12, weight: .semibold))
                                        Text(item.latestTag)
                                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1)
                                            .background(Color.primary.opacity(0.07), in: Capsule())
                                    }
                                    if !item.description.isEmpty {
                                        Text(item.description)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Text(item.asset.name)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)

                                if tracked {
                                    Text(l10n.t("discover.tracked"))
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.green)
                                } else {
                                    Button(l10n.t("discover.add")) {
                                        Task { await coordinator.addDiscoveredRepo(item, installImmediately: false) }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    if !item.isInstalledLocally {
                                        Button(l10n.t("action.install")) {
                                            Task { await coordinator.addDiscoveredRepo(item, installImmediately: true) }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .controlSize(.small)
                                    }
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75))
                        }
                    }
                    .padding(.trailing, 2)
                }
                .frame(height: 268)
            }
        }
        .padding(12)
    }
}

private struct AccountSettingsView: View {
    @ObservedObject var coordinator: FolioCoordinator
    @ObservedObject var l10n: L10n

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { coordinator.settings.includeInfinition },
                set: { enabled in coordinator.updateSettings { $0.includeInfinition = enabled } }
            )) {
                Text(l10n.t("account.builtin", ["name": GitHubAccount.builtIn]))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            let accounts = coordinator.settings.followedAccounts
            if !accounts.isEmpty {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(accounts, id: \.self) { account in
                            HStack {
                                Text("@\(account)").lineLimit(1)
                                Spacer()
                                Button(l10n.t("account.unfollow")) {
                                    coordinator.updateSettings { $0.followedAccounts.removeAll { $0 == account } }
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }
                .frame(height: CGFloat(min(accounts.count, 4)) * 27)
            }
            Text(l10n.t("account.hint"))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 11.5))
    }
}

// MARK: - Settings Tab

private struct SettingsTabView: View {
    @ObservedObject var coordinator: FolioCoordinator
    @ObservedObject var l10n: L10n

    @State private var tokenDraft: String = ""

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 10) {
                sectionCard(title: l10n.t("settings.section.install")) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(l10n.t("settings.check_interval"))
                                .font(.system(size: 11.5))
                            Spacer()
                            Picker("", selection: binding(\.checkIntervalHours)) {
                                ForEach(FolioSettings.allowedCheckHours, id: \.self) { hours in
                                    let title = hours == 0
                                        ? l10n.t("settings.interval.manual")
                                        : l10n.t("settings.interval.hours", ["count": "\(hours)"])
                                    Text(title).tag(hours)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 110)
                        }

                        toggleRow(l10n.t("settings.clear_quarantine"), isOn: binding(\.clearQuarantineOnInstall))
                        toggleRow(l10n.t("settings.verify_checksums"), isOn: binding(\.verifyChecksums))
                        toggleRow(l10n.t("settings.relaunch_running"), isOn: binding(\.relaunchRunningAppOnUpdate))
                        toggleRow(l10n.t("settings.include_prereleases"), isOn: binding(\.includePreReleases))
                    }
                }

                sectionCard(title: l10n.t("account.title")) {
                    AccountSettingsView(coordinator: coordinator, l10n: l10n)
                }

                sectionCard(title: l10n.t("settings.section.github")) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(coordinator.authSource == .none ? Color.orange : Color.green)
                                .frame(width: 7, height: 7)
                            Text(authStatusText)
                                .font(.system(size: 11, weight: .medium))
                            Spacer()
                            Button(l10n.t("auth.detect_gh")) {
                                coordinator.detectGHCLI()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }

                        HStack(spacing: 6) {
                            SecureField(l10n.t("auth.token_placeholder"), text: $tokenDraft)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))

                            Button(l10n.t("auth.save_token")) {
                                coordinator.saveKeychainToken(tokenDraft)
                                tokenDraft = ""
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .disabled(tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        if coordinator.authSource == .keychain {
                            Button(l10n.t("auth.clear_token"), role: .destructive) {
                                coordinator.clearKeychainToken()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }

                        if let banner = coordinator.authBanner {
                            BannerPill(banner: banner)
                        }
                    }
                }

                sectionCard(title: l10n.t("settings.section.general")) {
                    VStack(alignment: .leading, spacing: 8) {
                        toggleRow(l10n.t("settings.launch_at_login"), isOn: binding(\.launchAtLogin))

                        HStack {
                            Text(l10n.t("settings.language"))
                                .font(.system(size: 11.5))
                            Spacer()
                            Picker("", selection: binding(\.language)) {
                                Text(l10n.t("settings.language.system")).tag(AppLanguage.system)
                                Text(l10n.t("settings.language.en")).tag(AppLanguage.en)
                                Text(l10n.t("settings.language.fr")).tag(AppLanguage.fr)
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 115)
                        }
                    }
                }

                HStack {
                    Text(l10n.t("app.footprint", ["memory": l10n.formatBytesMB(coordinator.selfFootprintBytes)]))
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer()
                    let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
                    Text(l10n.t("app.version", ["version": ver]))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
            .padding(12)
        }
        .frame(height: 416)
    }

    private var authStatusText: String {
        switch coordinator.authSource {
        case .ghCLI:
            return l10n.t("auth.status_gh", ["login": coordinator.viewerLogin.isEmpty ? "GitHub" : coordinator.viewerLogin])
        case .keychain:
            return l10n.t("auth.status_keychain", ["login": coordinator.viewerLogin.isEmpty ? "GitHub" : coordinator.viewerLogin])
        case .none:
            return l10n.t("auth.status_public_only")
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11.5))
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    private func sectionCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
    }

    private func binding<T>(_ keyPath: WritableKeyPath<FolioSettings, T>) -> Binding<T> {
        Binding(
            get: { coordinator.settings[keyPath: keyPath] },
            set: { newValue in
                coordinator.updateSettings { $0[keyPath: keyPath] = newValue }
            }
        )
    }
}

struct BannerPill: View {
    let banner: FolioBanner

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(banner.isError ? Color.orange : Color.green)
            Text(banner.text)
                .font(.system(size: 11))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            (banner.isError ? Color.orange.opacity(0.12) : Color.green.opacity(0.12)),
            in: RoundedRectangle(cornerRadius: 7)
        )
    }
}
