import AppKit
import Foundation

@MainActor
public final class PowerStateMonitor {
    public var onPauseStateChanged: ((Bool) -> Void)?
    public private(set) var shouldPause: Bool = false

    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var isSystemSleeping = false
    private var isScreenSleeping = false
    private var isScreenLocked = false

    public init() {}

    public func start() {
        stop()
        let wsCenter = NSWorkspace.shared.notificationCenter

        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isSystemSleeping = true
                    self?.reevaluate()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isSystemSleeping = false
                    self?.isScreenSleeping = false
                    self?.reevaluate()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isScreenSleeping = true
                    self?.reevaluate()
                }
            }
        )
        workspaceObservers.append(
            wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isScreenSleeping = false
                    self?.reevaluate()
                }
            }
        )

        let distCenter = DistributedNotificationCenter.default()
        distributedObservers.append(
            distCenter.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isScreenLocked = true
                    self?.reevaluate()
                }
            }
        )
        distributedObservers.append(
            distCenter.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isScreenLocked = false
                    self?.reevaluate()
                }
            }
        )
    }

    public func stop() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for obs in workspaceObservers { wsCenter.removeObserver(obs) }
        workspaceObservers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for obs in distributedObservers { distCenter.removeObserver(obs) }
        distributedObservers.removeAll()
    }

    private func reevaluate() {
        let next = isSystemSleeping || isScreenSleeping || isScreenLocked
        if next != shouldPause {
            shouldPause = next
            onPauseStateChanged?(next)
        }
    }
}
