import Darwin
import Foundation

// This executable stays inside the previous bundle until the new one opens.
func launch(_ app: URL) -> Bool {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = ["-n", app.path]
    do {
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus == 0
    } catch {
        return false
    }
}

func relaunch() {
    let args = CommandLine.arguments
    guard args.count == 3, let parent = pid_t(args[1]) else { return }
    let previous = URL(fileURLWithPath: args[0]).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let destination = URL(fileURLWithPath: args[2])
    guard previous.lastPathComponent == "Previous.app",
          previous.deletingLastPathComponent().lastPathComponent.hasPrefix(".folio-update-"),
          destination.pathExtension == "app", previous != destination else { return }

    let exited = DispatchSemaphore(value: 0)
    let source = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .global())
    source.setEventHandler { exited.signal() }
    source.activate()
    defer { source.cancel() }
    if getppid() == parent, exited.wait(timeout: .now() + 60) == .timedOut { return }

    if !launch(destination) {
        guard renamex_np(previous.path, destination.path, UInt32(RENAME_SWAP)) == 0,
              launch(destination) else { return }
    }
    try? FileManager.default.removeItem(at: previous)
    rmdir(previous.deletingLastPathComponent().path)
}

relaunch()
