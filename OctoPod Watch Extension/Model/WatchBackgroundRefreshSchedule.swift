import Foundation

/// Pure main-thread state machine for watchOS complication background refresh scheduling.
/// Keeps at most one `scheduleBackgroundRefresh` submission in flight at a time and preserves
/// an already-accepted future schedule through the current wake so expiration or a rejected
/// replacement can never strand the refresh chain. Newly learned cadence (15m printing vs 60m
/// idle) is remembered and applied on the next scheduling cycle.
struct WatchBackgroundRefreshSchedule {
    static let printingIntervalMinutes = 15
    static let idleIntervalMinutes = 60
    static let maxRetries = 1
    static let retryCooldown: TimeInterval = 60

    struct Request: Equatable {
        let id: UInt64
        let token: String
        let date: Date
        let minutes: Int
    }

    private(set) var acceptedDate: Date?
    private(set) var acceptedMinutes: Int?
    private(set) var acceptedToken: String?
    private(set) var inFlightRequest: Request?
    private(set) var lastKnownCompletion: Double?

    private var latestRequestID: UInt64 = 0
    private var latestRefreshCycleID: UInt64 = 0
    private var activeRefreshCycleIDs: Set<UInt64> = []
    private var consumedInFlightTokens: Set<String> = []
    private var failureCount = 0
    private var lastFailureDate: Date?

    static func intervalMinutes(completion: Double) -> Int {
        (completion > 0 && completion < 100) ? printingIntervalMinutes : idleIntervalMinutes
    }

    func targetMinutes(fallbackCompletion: Double?, hasDefaultPrinter: Bool) -> Int {
        guard hasDefaultPrinter else {
            return Self.idleIntervalMinutes
        }
        return Self.intervalMinutes(completion: fallbackCompletion ?? lastKnownCompletion ?? 0)
    }

    func hasAcceptedSchedule(forMinutes minutes: Int? = nil, at now: Date = Date()) -> Bool {
        guard let acceptedDate, acceptedDate >= now else {
            return false
        }
        if let minutes {
            return acceptedMinutes == minutes
        }
        return true
    }

    var hasInFlightRequest: Bool {
        inFlightRequest != nil
    }

    var hasActiveRefreshCycle: Bool {
        !activeRefreshCycleIDs.isEmpty
    }

    /// Registers an active background refresh cycle and marks the delivered task token consumed.
    /// While any refresh cycle is active, complication pushes and retries still record cadence
    /// updates but defer WatchKit submission until the cycle ends.
    mutating func beginBackgroundRefresh(token: String? = nil) -> UInt64 {
        markTaskConsumed(token: token)
        latestRefreshCycleID += 1
        activeRefreshCycleIDs.insert(latestRefreshCycleID)
        return latestRefreshCycleID
    }

    mutating func endBackgroundRefresh(id: UInt64) {
        activeRefreshCycleIDs.remove(id)
    }

    /// Marks the delivered background refresh task as consumed using its `userInfo` token.
    /// Invalidates only the request that actually fired so delivering an older or untagged task
    /// cannot discard a newer identified future or in-flight schedule.
    mutating func markTaskConsumed(token: String? = nil) {
        failureCount = 0
        lastFailureDate = nil
        if let token {
            if acceptedToken == token {
                clearAcceptedSchedule()
            }
            if inFlightRequest?.token == token {
                consumedInFlightTokens.insert(token)
            }
        } else if acceptedToken == nil {
            clearAcceptedSchedule()
        }
    }

    /// Clears remembered printing progress (e.g. when the selected printer is removed).
    mutating func clearKnownCompletion() {
        lastKnownCompletion = nil
    }

    /// Records the latest cadence from a complication update and returns a request to submit now
    /// only if no refresh cycle is active, no future schedule is already accepted, and no
    /// submission is in flight.
    mutating func beginSchedule(completion: Double, now: Date = Date()) -> Request? {
        lastKnownCompletion = completion
        return nextRequestIfNeeded(minutes: Self.intervalMinutes(completion: completion), now: now)
    }

    /// Atomically ends `endingRefreshCycleID` (if provided), records the latest known cadence for
    /// a background task (post-refresh or expiration fallback), and returns a request to submit
    /// now only if no refresh cycle remains active, no future schedule is already accepted, and
    /// no submission is in flight.
    mutating func beginRearmIfNeeded(
        endingRefreshCycleID: UInt64? = nil,
        fallbackCompletion: Double? = nil,
        hasDefaultPrinter: Bool = true,
        now: Date = Date()
    ) -> Request? {
        if let endingRefreshCycleID {
            activeRefreshCycleIDs.remove(endingRefreshCycleID)
        }
        if !hasDefaultPrinter {
            clearKnownCompletion()
        } else if let fallbackCompletion {
            lastKnownCompletion = fallbackCompletion
        }
        let minutes = targetMinutes(fallbackCompletion: fallbackCompletion, hasDefaultPrinter: hasDefaultPrinter)
        return nextRequestIfNeeded(minutes: minutes, now: now)
    }

    /// Completes the in-flight request matching `id`. On failure, returns at most one bounded
    /// retry using the latest known cadence; if the in-flight task already fired before its
    /// callback arrived, returns a fresh successor request.
    mutating func finishSchedule(id: UInt64, succeeded: Bool, now: Date = Date()) -> (matched: Bool, nextRequest: Request?) {
        guard let finished = inFlightRequest, finished.id == id else {
            return (false, nil)
        }
        inFlightRequest = nil
        let wasAlreadyConsumed = consumedInFlightTokens.remove(finished.token) != nil
        if !wasAlreadyConsumed {
            if succeeded {
                acceptedDate = finished.date
                acceptedMinutes = finished.minutes
                acceptedToken = finished.token
                failureCount = 0
                lastFailureDate = nil
                return (true, nil)
            } else {
                failureCount += 1
                lastFailureDate = now
            }
        }
        let minutes = Self.intervalMinutes(completion: lastKnownCompletion ?? 0)
        return (true, nextRequestIfNeeded(minutes: minutes, now: now))
    }

    private mutating func nextRequestIfNeeded(minutes: Int, now: Date) -> Request? {
        guard activeRefreshCycleIDs.isEmpty, inFlightRequest == nil, !hasAcceptedSchedule(at: now) else {
            return nil
        }
        if let lastFailureDate {
            if now.timeIntervalSince(lastFailureDate) >= Self.retryCooldown {
                failureCount = 0
                self.lastFailureDate = nil
            } else if failureCount > Self.maxRetries {
                return nil
            }
        }
        latestRequestID += 1
        let targetDate = now.addingTimeInterval(Double(minutes * 60))
        let request = Request(id: latestRequestID, token: UUID().uuidString, date: targetDate, minutes: minutes)
        clearAcceptedSchedule()
        inFlightRequest = request
        return request
    }

    private mutating func clearAcceptedSchedule() {
        acceptedDate = nil
        acceptedMinutes = nil
        acceptedToken = nil
    }
}
