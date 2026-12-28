import Foundation
#if os(watchOS)
import WatchKit
#endif

/// App-level Watch background refresh scheduler serialized on the main queue.
/// Exists even on cold launch before ClockKit instantiates `ComplicationController`.
final class WatchBackgroundRefreshScheduler {
    typealias SubmitRefresh = (_ preferredDate: Date, _ userInfo: NSString, _ completion: @escaping (Error?) -> Void) -> Void

    #if os(watchOS)
    static let shared = WatchBackgroundRefreshScheduler()
    #endif

    private(set) var schedule = WatchBackgroundRefreshSchedule()
    private var settledWaiters: [(id: UInt64, completion: () -> Void)] = []
    private var nextWaiterID: UInt64 = 0
    private let submitRefresh: SubmitRefresh
    private let nowProvider: () -> Date

    var pendingWaiterCount: Int {
        settledWaiters.count
    }

    #if os(watchOS)
    convenience init() {
        self.init(submitRefresh: { preferredDate, userInfo, completion in
            WKApplication.shared().scheduleBackgroundRefresh(
                withPreferredDate: preferredDate,
                userInfo: userInfo,
                scheduledCompletion: completion
            )
        })
    }
    #endif

    init(
        submitRefresh: @escaping SubmitRefresh,
        nowProvider: @escaping () -> Date = Date.init
    ) {
        self.submitRefresh = submitRefresh
        self.nowProvider = nowProvider
    }

    /// Registers an active background refresh cycle and marks the delivered task consumed.
    /// While any refresh cycle is active, overlapping complication pushes record cadence updates
    /// without prematurely locking in a WatchKit schedule before the printer replies.
    @discardableResult
    func beginBackgroundRefresh(userInfo: Any?) -> UInt64 {
        let token = userInfo as? String
        return runSyncOnMain {
            let cycleID = self.schedule.beginBackgroundRefresh(token: token)
            if !self.schedule.hasInFlightRequest {
                self.drainWaiters()
            }
            return cycleID
        }
    }

    func schedule(completion: Double) {
        runOnMain {
            let now = self.nowProvider()
            if let request = self.schedule.beginSchedule(completion: completion, now: now) {
                self.submit(request, now: now)
            }
        }
    }

    /// Starts a best-effort background refresh schedule without blocking if none is currently
    /// accepted or in flight. Used as an early-expiration fallback when the task ends before
    /// post-refresh scheduling could run.
    func rearmIfNeeded(
        endingRefreshCycleID: UInt64? = nil,
        fallbackCompletion: Double?,
        hasDefaultPrinter: Bool
    ) {
        runOnMain {
            let now = self.nowProvider()
            if let request = self.schedule.beginRearmIfNeeded(
                endingRefreshCycleID: endingRefreshCycleID,
                fallbackCompletion: fallbackCompletion,
                hasDefaultPrinter: hasDefaultPrinter,
                now: now
            ) {
                self.submit(request, now: now)
            }
        }
    }

    /// Atomically ends `endingRefreshCycleID` (if provided), records post-refresh cadence, rearms
    /// if needed, and invokes `completion` once no submission is in flight.
    /// Returns an idempotent cancellation closure that removes only this waiter (releasing any
    /// captured task on timeout/expiration) while keeping any single in-flight submission intact.
    @discardableResult
    func ensureScheduled(
        endingRefreshCycleID: UInt64? = nil,
        fallbackCompletion: Double?,
        hasDefaultPrinter: Bool,
        completion: @escaping () -> Void
    ) -> () -> Void {
        return runSyncOnMain {
            let now = self.nowProvider()
            if let request = self.schedule.beginRearmIfNeeded(
                endingRefreshCycleID: endingRefreshCycleID,
                fallbackCompletion: fallbackCompletion,
                hasDefaultPrinter: hasDefaultPrinter,
                now: now
            ) {
                let waiterID = self.addWaiter(completion)
                self.submit(request, now: now)
                return { [weak self] in
                    self?.cancelWaiter(id: waiterID)
                }
            } else if self.schedule.hasInFlightRequest {
                let waiterID = self.addWaiter(completion)
                return { [weak self] in
                    self?.cancelWaiter(id: waiterID)
                }
            } else {
                completion()
                return {}
            }
        }
    }

    private func addWaiter(_ completion: @escaping () -> Void) -> UInt64 {
        nextWaiterID += 1
        let waiterID = nextWaiterID
        settledWaiters.append((id: waiterID, completion: completion))
        return waiterID
    }

    private func cancelWaiter(id: UInt64) {
        runOnMain {
            self.settledWaiters.removeAll { $0.id == id }
        }
    }

    private func submit(_ request: WatchBackgroundRefreshSchedule.Request, now: Date) {
        submitRefresh(request.date, request.token as NSString) { error in
            DispatchQueue.main.async {
                let completedAt = self.nowProvider()
                let result: (matched: Bool, nextRequest: WatchBackgroundRefreshSchedule.Request?)
                if let error {
                    result = self.schedule.finishSchedule(id: request.id, succeeded: false, now: completedAt)
                    NSLog("Error scheduling background refresh task: \(error.localizedDescription)")
                } else {
                    result = self.schedule.finishSchedule(id: request.id, succeeded: true, now: completedAt)
                    NSLog("WatchBackgroundRefreshScheduler: Next background update at %@ now: %@ seconds: %f", "\(request.date)", "\(now)", Double(request.minutes * 60))
                }
                guard result.matched else {
                    if !self.schedule.hasInFlightRequest {
                        self.drainWaiters()
                    }
                    return
                }
                if let nextRequest = result.nextRequest {
                    self.submit(nextRequest, now: completedAt)
                } else {
                    self.drainWaiters()
                }
            }
        }
    }

    private func drainWaiters() {
        let waiters = settledWaiters
        settledWaiters = []
        for waiter in waiters {
            waiter.completion()
        }
    }

    private func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    private func runSyncOnMain<T>(_ work: () -> T) -> T {
        if Thread.isMainThread {
            return work()
        } else {
            return DispatchQueue.main.sync(execute: work)
        }
    }
}
