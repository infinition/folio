import AppKit
import SwiftUI
import Foundation
import FolioCore

@MainActor
final class FolioAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let idx = CommandLine.arguments.firstIndex(of: "--render-screenshots"),
           idx + 1 < CommandLine.arguments.count {
            let outDir = URL(fileURLWithPath: CommandLine.arguments[idx + 1], isDirectory: true)
            renderScreenshots(to: outDir)
            NSApp.terminate(nil)
            return
        }

        if let bundleID = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            if running.count > 1 {
                NSApp.terminate(nil)
                return
            }
        }

        FolioCoordinator.shared.start()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        FolioCoordinator.shared.updatingFolio ? .terminateCancel : .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        FolioCoordinator.shared.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func renderScreenshots(to outDir: URL) {
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        L10n.shared.setLanguage(.en)

        let captures: [(String, FolioTab, CGFloat)] = [
            ("popover_library.png", .library, 518),
            ("popover_discover.png", .discover, 400),
            ("popover_permissions.png", .permissions, 604),
            ("popover_settings.png", .settings, 520)
        ]

        for (filename, tab, height) in captures {
            let coord = FolioCoordinator.makeDemoCoordinator(tab: tab)
            let width: CGFloat = 448
            let root = FolioPopoverView(coordinator: coord)
                .frame(width: width, height: height, alignment: .top)
                .background(Color(red: 0.11, green: 0.12, blue: 0.15))
                .environment(\.colorScheme, .dark)

            let hosting = NSHostingView(rootView: root)
            hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
            hosting.wantsLayer = true

            let win = NSWindow(
                contentRect: NSRect(x: -2400, y: -2400, width: width, height: height),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.appearance = NSAppearance(named: .darkAqua)
            win.backgroundColor = NSColor(red: 0.11, green: 0.12, blue: 0.15, alpha: 1.0)
            win.contentView = hosting
            win.orderFront(nil)

            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            hosting.layoutSubtreeIfNeeded()

            let scale: CGFloat = 2.0
            let pw = Int(hosting.bounds.width * scale)
            let ph = Int(hosting.bounds.height * scale)
            if let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pw,
                pixelsHigh: ph,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) {
                rep.size = hosting.bounds.size
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                if let png = rep.representation(using: .png, properties: [:]) {
                    try? png.write(to: outDir.appendingPathComponent(filename))
                }
            }
            win.orderOut(nil)
            win.close()
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = FolioAppDelegate()
app.delegate = delegate
app.run()
