import AppKit
import Foundation

public struct RunningAppDescriptor: Equatable, Sendable {
    public let pid: Int32
    public let bundleIdentifier: String?
    public let bundlePath: String?
    public let executablePath: String?
    public let isTerminated: Bool

    public init(
        pid: Int32 = 0,
        bundleIdentifier: String?,
        bundlePath: String?,
        executablePath: String? = nil,
        isTerminated: Bool = false
    ) {
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.bundlePath = bundlePath
        self.executablePath = executablePath
        self.isTerminated = isTerminated
    }

    public init(runningApp: NSRunningApplication) {
        self.pid = runningApp.processIdentifier
        self.bundleIdentifier = runningApp.bundleIdentifier
        self.bundlePath = runningApp.bundleURL?.path
        self.executablePath = runningApp.executableURL?.path
        self.isTerminated = runningApp.isTerminated
    }
}

public struct RunningAppSnapshot: Equatable, Sendable {
    public static let empty = RunningAppSnapshot(processes: [])

    public let bundleIdentifiers: Set<String>
    public let bundlePaths: Set<String>
    public let executablePaths: Set<String>

    public init(processes: [RunningAppDescriptor]) {
        var ids = Set<String>()
        var bundles = Set<String>()
        var executables = Set<String>()

        for process in processes where !process.isTerminated {
            if let bid = process.bundleIdentifier?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
               !bid.isEmpty {
                ids.insert(bid)
            }
            if let bundlePath = process.bundlePath, !bundlePath.isEmpty {
                bundles.insert(Self.normalizePath(bundlePath))
            }
            if let execPath = process.executablePath, !execPath.isEmpty {
                executables.insert(Self.normalizePath(execPath))
            }
        }

        self.bundleIdentifiers = ids
        self.bundlePaths = bundles
        self.executablePaths = executables
    }

    public static func normalizePath(_ rawPath: String) -> String {
        var path = URL(fileURLWithPath: rawPath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path.lowercased()
    }

    public func isRunning(_ repo: TrackedRepo) -> Bool {
        if let bid = repo.installedBundleID?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !bid.isEmpty,
           bundleIdentifiers.contains(bid) {
            return true
        }

        if let appPath = repo.installedAppPath, !appPath.isEmpty {
            let normalizedApp = Self.normalizePath(appPath)
            if bundlePaths.contains(normalizedApp) {
                return true
            }
            let macOSPrefix = normalizedApp + "/contents/macos/"
            if executablePaths.contains(where: { $0.hasPrefix(macOSPrefix) }) {
                return true
            }
        }

        return false
    }

    public static func matches(process: RunningAppDescriptor, repo: TrackedRepo) -> Bool {
        guard !process.isTerminated else { return false }

        if let repoBid = repo.installedBundleID?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !repoBid.isEmpty,
           let procBid = process.bundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           procBid == repoBid {
            return true
        }

        if let appPath = repo.installedAppPath, !appPath.isEmpty {
            let normalizedApp = normalizePath(appPath)
            if let procBundle = process.bundlePath,
               !procBundle.isEmpty,
               normalizePath(procBundle) == normalizedApp {
                return true
            }
            if let procExec = process.executablePath, !procExec.isEmpty {
                let normalizedExec = normalizePath(procExec)
                let macOSPrefix = normalizedApp + "/contents/macos/"
                if normalizedExec.hasPrefix(macOSPrefix) {
                    return true
                }
            }
        }

        return false
    }
}

public protocol RunningAppProcessHandle: AnyObject {
    var processIdentifier: Int32 { get }
    var isTerminated: Bool { get }
    @discardableResult func terminate() -> Bool
    @discardableResult func forceTerminate() -> Bool
}

extension NSRunningApplication: RunningAppProcessHandle {}

public enum RunningAppTerminator {
    @MainActor
    public static func terminateApps(
        _ handles: [any RunningAppProcessHandle],
        gracePeriod: TimeInterval = 1.5,
        pollInterval: TimeInterval = 0.1,
        forceWait: TimeInterval = 1.0
    ) async -> Bool {
        let live = handles.filter { !$0.isTerminated }
        guard !live.isEmpty else { return false }

        for app in live {
            _ = app.terminate()
        }

        let sleepNs = UInt64(max(0.01, pollInterval) * 1_000_000_000)
        let gracefulDeadline = Date().addingTimeInterval(max(0, gracePeriod))
        while Date() < gracefulDeadline {
            if live.allSatisfy(\.isTerminated) {
                return true
            }
            try? await Task.sleep(nanoseconds: sleepNs)
        }

        let stubborn = live.filter { !$0.isTerminated }
        if !stubborn.isEmpty {
            for app in stubborn {
                _ = app.forceTerminate()
            }
            let forceDeadline = Date().addingTimeInterval(max(0, forceWait))
            while Date() < forceDeadline {
                if live.allSatisfy(\.isTerminated) {
                    return true
                }
                try? await Task.sleep(nanoseconds: sleepNs)
            }
        }

        return live.allSatisfy(\.isTerminated)
    }
}

@MainActor
public protocol RunningAppControlling: AnyObject {
    func currentRunningProcesses() -> [RunningAppDescriptor]
    func openApplication(at url: URL) async -> Bool
    func terminateMatchingApps(for repo: TrackedRepo) async -> Bool
}

@MainActor
public final class WorkspaceRunningAppController: RunningAppControlling {
    public init() {}

    public func currentRunningProcesses() -> [RunningAppDescriptor] {
        NSWorkspace.shared.runningApplications.map(RunningAppDescriptor.init(runningApp:))
    }

    public func openApplication(at url: URL) async -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            return true
        } catch {
            return false
        }
    }

    public func terminateMatchingApps(for repo: TrackedRepo) async -> Bool {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let matching = NSWorkspace.shared.runningApplications.filter { app in
            RunningAppSnapshot.matches(process: RunningAppDescriptor(runningApp: app), repo: repo)
        }
        guard !matching.isEmpty else { return false }

        let others = matching.filter { $0.processIdentifier != selfPID }
        let includesSelf = matching.contains { $0.processIdentifier == selfPID }

        var terminatedOthers = true
        if !others.isEmpty {
            terminatedOthers = await RunningAppTerminator.terminateApps(others)
        }

        if includesSelf {
            NSApp.terminate(nil)
        }

        return terminatedOthers || includesSelf
    }
}
