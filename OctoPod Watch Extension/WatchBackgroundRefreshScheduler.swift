import WatchKit

/// App-level Watch background refresh scheduler serialized on the main queue.
/// Exists even on cold launch before ClockKit instantiates `ComplicationController`.
final class WatchBackgroundRefreshScheduler {
    static let shared = WatchBackgroundRefreshScheduler()

    private var schedule = WatchBackgroundRefreshSchedule()
    private var settledWaiters: [() -> Void] = []

    func markTaskConsumed(userInfo: Any?) {
        let token = userInfo as? String
        runOnMain {
            self.schedule.markTaskConsumed(token: token)
            if !self.schedule.hasInFlightRequest {
                self.drainWaiters()
            }
        }
    }

    func schedule(completion: Double) {
        runOnMain {
            let now = Date()
            if let request = self.schedule.beginSchedule(completion: completion, now: now) {
                self.submit(request, now: now)
            }
        }
    }

    /// Starts a background refresh schedule without blocking if none is currently accepted or in flight.
    /// Called at task start so WatchKit acceptance and any rejection retry finish inside the 8s deadline.
    func rearmIfNeeded(fallbackCompletion: Double?, hasDefaultPrinter: Bool) {
        runOnMain {
            let now = Date()
            if let request = self.schedule.beginRearmIfNeeded(
                fallbackCompletion: fallbackCompletion,
                hasDefaultPrinter: hasDefaultPrinter,
                now: now
            ) {
                self.submit(request, now: now)
            }
        }
    }

    /// Records post-refresh cadence, rearms if needed, and invokes `completion` once no submission is in flight.
    func ensureScheduled(
        fallbackCompletion: Double?,
        hasDefaultPrinter: Bool,
        completion: @escaping () -> Void
    ) {
        runOnMain {
            let now = Date()
            if let request = self.schedule.beginRearmIfNeeded(
                fallbackCompletion: fallbackCompletion,
                hasDefaultPrinter: hasDefaultPrinter,
                now: now
            ) {
                self.settledWaiters.append(completion)
                self.submit(request, now: now)
            } else if self.schedule.hasInFlightRequest {
                self.settledWaiters.append(completion)
            } else {
                completion()
            }
        }
    }

    private func submit(_ request: WatchBackgroundRefreshSchedule.Request, now: Date) {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: request.date, userInfo: request.token as NSString) { error in
            DispatchQueue.main.async {
                let completedAt = Date()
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
            waiter()
        }
    }

    private func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
}
