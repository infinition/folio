import AppKit
import SwiftUI

struct PermissionsTabView: View {
    @ObservedObject var coordinator: FolioCoordinator
    @ObservedObject var l10n: L10n

    @State private var selectedCategoryID: String?
    @State private var manualBundleID: String = ""

    private var availableCategories: [PrivacyPermissionCategory] {
        var seen: [String: PrivacyPermissionCategory] = [:]
        for app in coordinator.permissionApps {
            for grant in app.categories {
                seen[grant.category.id] = grant.category
            }
        }
        return seen.values.sorted { lhs, rhs in
            let li = PrivacyPermissionCatalog.sortIndex(for: lhs)
            let ri = PrivacyPermissionCatalog.sortIndex(for: rhs)
            if li != ri { return li < ri }
            return lhs.id.localizedCaseInsensitiveCompare(rhs.id) == .orderedAscending
        }
    }

    private var filteredApps: [AppPrivacyPermission] {
        guard let selectedCategoryID else { return coordinator.permissionApps }
        return coordinator.permissionApps.filter { app in
            app.categories.contains { $0.category.id == selectedCategoryID }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header

            if !coordinator.isPermissionsDatabaseReadable {
                fullDiskAccessCard
            }

            if coordinator.isLoadingPermissions && coordinator.permissionApps.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(l10n.t("permissions.loading"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
            } else if coordinator.permissionApps.isEmpty {
                emptyState
            } else {
                categoryFilter

                if filteredApps.isEmpty {
                    Text(l10n.t("permissions.no_filter_match"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 7) {
                            ForEach(filteredApps) { app in
                                PermissionAppRow(
                                    app: app,
                                    l10n: l10n,
                                    resettingKeys: coordinator.resettingPermissionKeys,
                                    onResetAll: { coordinator.resetPermissions(for: app) },
                                    onResetCategory: { category in
                                        coordinator.resetPermissions(for: app, category: category)
                                    }
                                )
                            }
                        }
                        .padding(.trailing, 2)
                    }
                    .frame(height: 284)
                }
            }

            if let banner = coordinator.permissionsBanner {
                BannerPill(banner: banner)
            }

            manualResetCard

            Text(l10n.t("permissions.relaunch_note"))
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .onAppear { coordinator.refreshPermissions() }
        .onChange(of: availableCategories.map(\.id)) { _, ids in
            if let selectedCategoryID, !ids.contains(selectedCategoryID) {
                self.selectedCategoryID = nil
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(l10n.t("permissions.subtitle"))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                selectedCategoryID = nil
                coordinator.refreshPermissions()
            } label: {
                if coordinator.isLoadingPermissions {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
            .buttonStyle(.borderless)
            .disabled(coordinator.isLoadingPermissions)
            .help(l10n.t("permissions.refresh"))
        }
    }

    private var categoryFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                categoryPill(id: nil, title: l10n.t("permissions.filter.all"), count: coordinator.permissionApps.count)
                ForEach(availableCategories) { category in
                    let count = coordinator.permissionApps.filter { app in
                        app.categories.contains { $0.category.id == category.id }
                    }.count
                    categoryPill(id: category.id, title: category.title(l10n), count: count)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func categoryPill(id: String?, title: String, count: Int) -> some View {
        let selected = selectedCategoryID == id
        return Button {
            selectedCategoryID = id
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .padding(.horizontal, 4)
                    .padding(.vertical, 0.5)
                    .background((selected ? Color.accentColor : Color.primary).opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                selected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(0.06),
                in: Capsule()
            )
            .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.85))
        }
        .buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "lock.shield")
                .font(.system(size: 24))
                .foregroundStyle(.secondary.opacity(0.75))
            Text(
                coordinator.isPermissionsDatabaseReadable
                    ? l10n.t("permissions.empty")
                    : l10n.t("permissions.empty_unreadable")
            )
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 12)
    }

    private var fullDiskAccessCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.orange)
                Text(l10n.t("permissions.fda_title"))
                    .font(.system(size: 11.5, weight: .semibold))
            }
            Text(l10n.t("permissions.fda_body"))
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(l10n.t("permissions.fda_open")) {
                coordinator.openFullDiskAccessSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.75))
    }

    private var manualResetCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(l10n.t("permissions.manual_title"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                TextField(l10n.t("permissions.manual_placeholder"), text: $manualBundleID)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .onSubmit { submitManual() }
                Button(role: .destructive, action: submitManual) {
                    Text(l10n.t("permissions.reset_all"))
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                    .disabled(manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text(l10n.t("permissions.manual_help"))
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
    }

    private func submitManual() {
        let raw = manualBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        coordinator.resetPermissionsManually(bundleID: raw)
        manualBundleID = ""
    }
}

private struct PermissionAppRow: View {
    let app: AppPrivacyPermission
    @ObservedObject var l10n: L10n
    let resettingKeys: Set<String>
    let onResetAll: () -> Void
    let onResetCategory: (PrivacyPermissionCategory) -> Void

    @State private var isHovered = false

    private var resettingAll: Bool {
        resettingKeys.contains("\(app.bundleID)|All")
    }

    private func isResetting(_ category: PrivacyPermissionCategory) -> Bool {
        resettingKeys.contains("\(app.bundleID)|\(category.id)")
    }

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            appIcon

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(app.appName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(l10n.plural("permissions.category_count", count: app.categories.count))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }

                Text(app.bundleID)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                PermissionFlowLayout(spacing: 4, lineSpacing: 4) {
                    ForEach(app.categories) { grant in
                        categoryChip(grant)
                    }
                }
                .padding(.top, 1)
            }

            Spacer(minLength: 2)

            Button(role: .destructive, action: onResetAll) {
                HStack(spacing: 3) {
                    if resettingAll {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "eraser")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    Text(l10n.t("permissions.reset_all"))
                        .font(.system(size: 10.5, weight: .semibold))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(resettingAll)
            .help(l10n.t("permissions.reset_all_help"))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            (isHovered ? Color.primary.opacity(0.075) : Color.primary.opacity(0.04)),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
        )
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var appIcon: some View {
        if let nsImage = LocalAppScanner.icon(forAppPath: app.appPath) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 30, height: 30)
                Image(systemName: "lock.shield")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func categoryChip(_ grant: PrivacyCategoryGrant) -> some View {
        let resetting = isResetting(grant.category)
        let title = grant.category.title(l10n)
        return Button {
            onResetCategory(grant.category)
        } label: {
            HStack(spacing: 3) {
                if resetting {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle()
                        .fill(grant.granted ? Color.green : Color.orange)
                        .frame(width: 4.5, height: 4.5)
                }
                Image(systemName: grant.category.iconName)
                    .font(.system(size: 8.5, weight: .medium))
                Text(title)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(Color.primary.opacity(0.88))
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2.5)
            .background(Color.primary.opacity(0.07), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .disabled(resetting)
        .help(l10n.t("permissions.reset_category_help", ["category": title]))
    }
}

private struct PermissionFlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x + size.width)
            x += size.width + spacing
        }
        return CGSize(width: min(widest, maxWidth), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            lineHeight = max(lineHeight, size.height)
            x += size.width + spacing
        }
    }
}
