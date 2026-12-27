import Foundation

/// Pure main-thread state machine for draining `WKWatchConnectivityRefreshBackgroundTask`
/// waiters once `WCSession` is activated and has no pending background content (or cannot activate).
/// Never invokes completion callbacks during mutating methods so callers can safely re-enter
/// (e.g. removing a waiter from a task completion handler) without violating Swift exclusivity.
struct WatchConnectivityTaskDrain {
    enum SessionStatus: Equatable {
        case unsupported
        case activating
        case activated(hasContentPending: Bool)
        case activationFailed
    }

    enum EnqueueResult: Equatable {
        case completeNow
        case queued(UInt64)
    }

    private struct Waiter {
        let id: UInt64
        let complete: () -> Void
    }

    private var nextID: UInt64 = 0
    private var waiters: [Waiter] = []
    private(set) var status: SessionStatus = .activating

    var pendingCount: Int {
        waiters.count
    }

    /// Registers a connectivity task completion callback. Returns `.completeNow` when the caller
    /// should complete immediately after this call returns, or `.queued(id)` to track the waiter.
    mutating func enqueue(status: SessionStatus, complete: @escaping () -> Void) -> EnqueueResult {
        self.status = status
        if shouldDrain(for: status) {
            return .completeNow
        }
        nextID += 1
        let id = nextID
        waiters.append(Waiter(id: id, complete: complete))
        return .queued(id)
    }

    /// Updates session state and returns all queued completion callbacks that should now run
    /// (once activated with no pending content, or when activation failed/unsupported).
    mutating func update(status: SessionStatus) -> [() -> Void] {
        self.status = status
        guard shouldDrain(for: status), !waiters.isEmpty else {
            return []
        }
        let toComplete = waiters
        waiters = []
        return toComplete.map { $0.complete }
    }

    /// Removes a waiter (e.g., after its task expired or hit the safety deadline).
    mutating func remove(id: UInt64) {
        waiters.removeAll { $0.id == id }
    }

    private func shouldDrain(for status: SessionStatus) -> Bool {
        switch status {
        case .unsupported, .activationFailed:
            return true
        case .activating:
            return false
        case .activated(let hasContentPending):
            return !hasContentPending
        }
    }
}
