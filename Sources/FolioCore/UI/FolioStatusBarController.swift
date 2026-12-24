import AppKit
import SwiftUI

@MainActor
public final class FolioStatusBarController: NSObject, NSPopoverDelegate, NSMenuDelegate {
    private static let autosaveName = "com.infinition.Folio.statusItem"

    private unowned let coordinator: FolioCoordinator
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var outsideClickMonitor: Any?

    public init(coordinator: FolioCoordinator) {
        self.coordinator = coordinator
        super.init()
    }

    public func install() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = Self.autosaveName

        if let button = item.button {
            button.title = ""
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(handleStatusBarClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("Folio")
        }

        self.statusItem = item
        updateAppearance()
    }

    public func uninstall() {
        closePopover()
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        statusItem = nil
    }

    public func updateAppearance() {
        guard let item = statusItem, let button = item.button else { return }
        let updates = coordinator.updatesAvailableCount
        let l10n = L10n.shared

        button.image = Self.makeStatusIcon(updateCount: updates)
        if updates > 0 {
            button.toolTip = "\(l10n.t("app.name")): \(l10n.plural("library.updates_badge", count: updates))"
        } else {
            button.toolTip = l10n.t("app.tooltip_idle")
        }
    }

    // MARK: - Native Click Handling (macOS 27 NSSceneStatusItem compatible)

    @objc private func handleStatusBarClick() {
        let event = NSApp.currentEvent
        let isSecondary = event?.type == .rightMouseUp
            || event?.modifierFlags.contains(.control) == true
            || event?.modifierFlags.contains(.option) == true

        if isSecondary {
            closePopover()
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    public func togglePopover() {
        if let pop = popover, pop.isShown {
            closePopover()
        } else {
            openPopover()
        }
    }

    public func openPopover(selecting tab: FolioTab? = nil) {
        if let tab {
            coordinator.selectedTab = tab
        }
        guard let button = statusItem?.button else { return }

        coordinator.setPopoverOpen(true)

        let pop = popover ?? makePopover()
        if pop.contentViewController == nil {
            let hosting = NSHostingController(rootView: FolioPopoverView(coordinator: coordinator))
            hosting.sizingOptions = [.preferredContentSize]
            pop.contentViewController = hosting
        }

        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        installOutsideClickMonitor()
    }

    public func closePopover() {
        removeOutsideClickMonitor()
        if let pop = popover, pop.isShown {
            pop.performClose(nil)
        } else {
            teardownPopoverContent()
        }
    }

    public func popoverDidClose(_ notification: Notification) {
        removeOutsideClickMonitor()
        teardownPopoverContent()
    }

    private func teardownPopoverContent() {
        coordinator.setPopoverOpen(false)
        popover?.contentViewController = nil
    }

    private func makePopover() -> NSPopover {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        self.popover = pop
        return pop
    }

    private func installOutsideClickMonitor() {
        removeOutsideClickMonitor()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.closePopover()
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    // MARK: - Native Context Menu

    private func showContextMenu() {
        guard let item = statusItem, let button = item.button else { return }
        let l10n = L10n.shared
        let menu = NSMenu()
        menu.delegate = self

        let openItem = NSMenuItem(title: l10n.t("app.open_library"), action: #selector(menuOpenLibrary), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let checkItem = NSMenuItem(title: l10n.t("app.check_updates"), action: #selector(menuCheckUpdates), keyEquivalent: "r")
        checkItem.target = self
        menu.addItem(checkItem)

        if coordinator.updatesAvailableCount > 0 {
            let updateAll = NSMenuItem(
                title: l10n.t("library.update_all", ["count": "\(coordinator.updatesAvailableCount)"]),
                action: #selector(menuUpdateAll),
                keyEquivalent: ""
            )
            updateAll.target = self
            menu.addItem(updateAll)
        }

        menu.addItem(.separator())

        let discoverItem = NSMenuItem(title: l10n.t("tab.discover"), action: #selector(menuOpenDiscover), keyEquivalent: "")
        discoverItem.target = self
        menu.addItem(discoverItem)

        let permissionsItem = NSMenuItem(title: l10n.t("tab.permissions"), action: #selector(menuOpenPermissions), keyEquivalent: "")
        permissionsItem.target = self
        menu.addItem(permissionsItem)

        let settingsItem = NSMenuItem(title: l10n.t("tab.settings"), action: #selector(menuOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: l10n.t("app.quit"), action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        button.performClick(nil)
        item.menu = nil
    }

    public func menuDidClose(_ menu: NSMenu) {
        statusItem?.menu = nil
    }

    @objc private func menuOpenLibrary() { openPopover(selecting: .library) }
    @objc private func menuOpenDiscover() { openPopover(selecting: .discover) }
    @objc private func menuOpenPermissions() { openPopover(selecting: .permissions) }
    @objc private func menuOpenSettings() { openPopover(selecting: .settings) }
    @objc private func menuCheckUpdates() { Task { await coordinator.checkAllUpdates() } }
    @objc private func menuUpdateAll() { Task { await coordinator.installAllUpdates() } }
    @objc private func menuQuit() { coordinator.quitApplication() }

    // MARK: - Crisp Menu Bar Icon (Template when idle, Red Update Badge when updates exist)

    private static func makeStatusIcon(updateCount: Int) -> NSImage {
        let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
        let baseSymbol = NSImage(systemSymbolName: "books.vertical.fill", accessibilityDescription: "Folio")?
            .withSymbolConfiguration(cfg)

        if updateCount <= 0, let sym = baseSymbol {
            sym.isTemplate = true
            return sym
        }

        let size = NSSize(width: 24, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            if let sym = baseSymbol {
                let s = sym.size
                let drawRect = NSRect(
                    x: round((rect.width - s.width) / 2.0) - 2.0,
                    y: round((rect.height - s.height) / 2.0),
                    width: s.width,
                    height: s.height
                )
                let tinted = sym.copy() as? NSImage ?? sym
                tinted.isTemplate = false
                tinted.lockFocus()
                NSColor.labelColor.set()
                NSRect(origin: .zero, size: tinted.size).fill(using: .sourceAtop)
                tinted.unlockFocus()
                tinted.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            }

            // Crisp iOS-style update badge dot/pill at top-right
            let label = updateCount > 9 ? "9+" : "\(updateCount)"
            let badgeW: CGFloat = updateCount > 9 ? 14 : 11
            let badgeH: CGFloat = 11
            let badgeRect = NSRect(x: rect.maxX - badgeW - 0.5, y: rect.maxY - badgeH - 0.5, width: badgeW, height: badgeH)
            NSColor(red: 1.0, green: 0.23, blue: 0.19, alpha: 1.0).setFill()
            NSBezierPath(roundedRect: badgeRect, xRadius: badgeH / 2.0, yRadius: badgeH / 2.0).fill()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 7.5, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            let textSize = (label as NSString).size(withAttributes: attrs)
            let textRect = NSRect(
                x: badgeRect.midX - textSize.width / 2.0,
                y: badgeRect.midY - textSize.height / 2.0,
                width: textSize.width,
                height: textSize.height
            )
            (label as NSString).draw(in: textRect, withAttributes: attrs)
            return true
        }
        img.isTemplate = false
        return img
    }
}
