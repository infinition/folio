import Foundation
import XCTest
@testable import FolioCore

final class RunningAppServiceTests: XCTestCase {
    private func makeRepo(
        owner: String = "infinition",
        repo: String = "DockDock",
        bundleID: String? = "com.infinition.DockDock",
        appPath: String? = "/Applications/DockDock.app"
    ) -> TrackedRepo {
        var r = TrackedRepo(owner: owner, repo: repo, displayName: repo)
        r.installedBundleID = bundleID
        r.installedAppPath = appPath
        return r
    }

    func testSnapshotMatchesByBundleIDCaseInsensitive() {
        let repo = makeRepo(bundleID: "com.infinition.DockDock", appPath: "/Applications/DockDock.app")
        let snapshot = RunningAppSnapshot(processes: [
            RunningAppDescriptor(
                pid: 101,
                bundleIdentifier: "COM.INFINITION.DOCKDOCK",
                bundlePath: "/Some/Other/Location.app"
            )
        ])
        XCTAssertTrue(snapshot.isRunning(repo))
    }

    func testSnapshotMatchesByNormalizedBundlePathFallback() {
        let repo = makeRepo(bundleID: nil, appPath: "/Applications/Headroom.app/")
        let snapshot = RunningAppSnapshot(processes: [
            RunningAppDescriptor(
                pid: 102,
                bundleIdentifier: nil,
                bundlePath: "/applications/headroom.app"
            )
        ])
        XCTAssertTrue(snapshot.isRunning(repo))
    }

    func testSnapshotMatchesByContentsMacOSExecutableFallback() {
        let repo = makeRepo(bundleID: nil, appPath: "/Applications/MyTool.app")
        let snapshot = RunningAppSnapshot(processes: [
            RunningAppDescriptor(
                pid: 103,
                bundleIdentifier: nil,
                bundlePath: nil,
                executablePath: "/Applications/MyTool.app/Contents/MacOS/MyTool"
            )
        ])
        XCTAssertTrue(snapshot.isRunning(repo))
    }

    func testSnapshotIgnoresTerminatedProcessesAndAppExtensions() {
        let albedo = makeRepo(
            repo: "Albedo",
            bundleID: "com.infinition.albedo",
            appPath: "/Applications/Albedo.app"
        )
        let snapshot = RunningAppSnapshot(processes: [
            RunningAppDescriptor(
                pid: 201,
                bundleIdentifier: "com.infinition.albedo",
                bundlePath: "/Applications/Albedo.app",
                isTerminated: true
            ),
            RunningAppDescriptor(
                pid: 202,
                bundleIdentifier: "com.infinition.albedo.thumbnail",
                bundlePath: "/Applications/Albedo.app/Contents/PlugIns/AlbedoThumbnail.appex",
                executablePath: "/Applications/Albedo.app/Contents/PlugIns/AlbedoThumbnail.appex/Contents/MacOS/AlbedoThumbnail"
            )
        ])
        XCTAssertFalse(snapshot.isRunning(albedo))
        XCTAssertFalse(RunningAppSnapshot.matches(
            process: RunningAppDescriptor(
                pid: 202,
                bundleIdentifier: "com.infinition.albedo.thumbnail",
                bundlePath: "/Applications/Albedo.app/Contents/PlugIns/AlbedoThumbnail.appex",
                executablePath: "/Applications/Albedo.app/Contents/PlugIns/AlbedoThumbnail.appex/Contents/MacOS/AlbedoThumbnail"
            ),
            repo: albedo
        ))
    }

    @MainActor
    func testTerminatorGracefulExitSkipsForceTerminate() async {
        final class GracefulMockHandle: RunningAppProcessHandle {
            let processIdentifier: Int32 = 301
            var isTerminated = false
            var terminateCalls = 0
            var forceTerminateCalls = 0

            func terminate() -> Bool {
                terminateCalls += 1
                isTerminated = true
                return true
            }

            func forceTerminate() -> Bool {
                forceTerminateCalls += 1
                isTerminated = true
                return true
            }
        }

        let handle = GracefulMockHandle()
        let result = await RunningAppTerminator.terminateApps(
            [handle],
            gracePeriod: 0.2,
            pollInterval: 0.02,
            forceWait: 0.2
        )

        XCTAssertTrue(result)
        XCTAssertEqual(handle.terminateCalls, 1)
        XCTAssertEqual(handle.forceTerminateCalls, 0)
    }

    @MainActor
    func testTerminatorEscalatesToForceTerminateForStubbornApps() async {
        final class StubbornMockHandle: RunningAppProcessHandle {
            let processIdentifier: Int32
            var isTerminated = false
            var terminateCalls = 0
            var forceTerminateCalls = 0
            let ignoresGraceful: Bool

            init(pid: Int32, ignoresGraceful: Bool) {
                self.processIdentifier = pid
                self.ignoresGraceful = ignoresGraceful
            }

            func terminate() -> Bool {
                terminateCalls += 1
                if !ignoresGraceful {
                    isTerminated = true
                }
                return true
            }

            func forceTerminate() -> Bool {
                forceTerminateCalls += 1
                isTerminated = true
                return true
            }
        }

        let graceful = StubbornMockHandle(pid: 401, ignoresGraceful: false)
        let stubborn = StubbornMockHandle(pid: 402, ignoresGraceful: true)

        let result = await RunningAppTerminator.terminateApps(
            [graceful, stubborn],
            gracePeriod: 0.06,
            pollInterval: 0.02,
            forceWait: 0.1
        )

        XCTAssertTrue(result)
        XCTAssertEqual(graceful.terminateCalls, 1)
        XCTAssertEqual(graceful.forceTerminateCalls, 0)
        XCTAssertEqual(stubborn.terminateCalls, 1)
        XCTAssertEqual(stubborn.forceTerminateCalls, 1)
    }

    @MainActor
    func testCoordinatorUpdatesRunningStateOnOpenAndClose() async throws {
        @MainActor
        final class MockRunningAppController: RunningAppControlling {
            var processes: [RunningAppDescriptor] = []
            var openCalls = 0
            var terminateCalls = 0

            func currentRunningProcesses() -> [RunningAppDescriptor] {
                processes
            }

            func openApplication(at url: URL) async -> Bool {
                openCalls += 1
                processes = [
                    RunningAppDescriptor(
                        pid: 999,
                        bundleIdentifier: "com.infinition.FakeApp",
                        bundlePath: url.path
                    )
                ]
                return true
            }

            func terminateMatchingApps(for repo: TrackedRepo) async -> Bool {
                terminateCalls += 1
                processes.removeAll { RunningAppSnapshot.matches(process: $0, repo: repo) }
                return true
            }
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("folio-test-\(UUID().uuidString)", isDirectory: true)
        let fakeAppURL = tempDir.appendingPathComponent("FakeApp.app", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeAppURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let suite = "com.infinition.Folio.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let settingsStore = SettingsStore(defaults: defaults, storageKey: "test")
        let libraryStore = LibraryStore(fileURL: tempDir.appendingPathComponent("library.json"))
        let mockController = MockRunningAppController()

        let coordinator = FolioCoordinator(
            settingsStore: settingsStore,
            libraryStore: libraryStore,
            runningAppController: mockController,
            isDemoMode: true
        )

        let repo = makeRepo(
            repo: "FakeApp",
            bundleID: "com.infinition.FakeApp",
            appPath: fakeAppURL.path
        )

        XCTAssertFalse(coordinator.isRunning(repo))

        coordinator.openInstalledApp(repo)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(mockController.openCalls, 1)
        XCTAssertTrue(coordinator.isRunning(repo))

        coordinator.closeInstalledApp(repo)
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertEqual(mockController.terminateCalls, 1)
        XCTAssertFalse(coordinator.isRunning(repo))
        XCTAssertFalse(coordinator.terminatingRepoIDs.contains(repo.id))
    }
}
