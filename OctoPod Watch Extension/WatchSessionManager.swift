import Foundation
import WatchConnectivity

class WatchSessionManager: NSObject, WCSessionDelegate {
    
    static let instance = WatchSessionManager()
    
    var session: WCSession?

    private var drain = WatchConnectivityTaskDrain()
    private var isActivating = false
    private var wasActivated = false
    private var activationFailed = false
    private var activationStateObservation: NSKeyValueObservation?
    private var hasContentPendingObservation: NSKeyValueObservation?

    deinit {
        activationStateObservation?.invalidate()
        hasContentPendingObservation?.invalidate()
    }

    // MARK: - WCSession functions

    // Try initiating a connection to the iOS App
    func startSession() {
        runOnMain {
            self.ensureSessionStarted()
            self.evaluatePendingBackgroundTasks()
        }
    }

    /// Defers completion of a `WKWatchConnectivityRefreshBackgroundTask` until `WCSession` is
    /// activated and `hasContentPending` drains (or activation cannot complete). Always evaluates
    /// asynchronously on main so main-queue updates enqueued by `WCSessionDelegate` run first.
    /// Returns a cancellation closure to drop the waiter if the task expires or times out.
    func waitForPendingBackgroundTransfers(
        isActive: @escaping () -> Bool,
        completion: @escaping () -> Void
    ) -> () -> Void {
        var waiterID: UInt64?
        var cancelled = false

        runOnMain {
            self.ensureSessionStarted()
        }

        DispatchQueue.main.async {
            guard !cancelled, isActive() else {
                return
            }
            switch self.drain.enqueue(status: self.currentDrainStatus(), complete: completion) {
            case .completeNow:
                completion()
            case .queued(let id):
                waiterID = id
            }
        }

        return { [weak self] in
            let cancel = {
                cancelled = true
                if let id = waiterID {
                    waiterID = nil
                    self?.drain.remove(id: id)
                }
            }
            if Thread.isMainThread {
                cancel()
            } else {
                DispatchQueue.main.async(execute: cancel)
            }
        }
    }
    
    func updateApplicationContext(context: [String : Any]) {
        do {
            try session?.updateApplicationContext(context)
        }
        catch {
            NSLog("Failed to request iOS app to update context \(context). Error: \(error)")
        }
    }
    
    func refreshPrinters(done: (() -> Void)?) {
        if let session = session {
            requestPrinters(session, done: done)
        } else {
            done?()
        }
    }
    
    // MARK: - WCSessionDelegate
    
    /** Called when the session has completed activation. If session state is WCSessionActivationStateNotActivated there will be an error with more details. */
    public func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated {
            // If we never got printers information then request it
            // When printer info changes, iOS app will send printers information using
            // applicationContext so there is no need to fetch it every time a session is activated
            if PrinterManager.instance.printers.isEmpty {
                requestPrinters(session, done: nil)
            }
        }
        DispatchQueue.main.async {
            self.isActivating = false
            if activationState == .activated {
                self.wasActivated = true
                self.activationFailed = false
            } else {
                self.wasActivated = false
                self.activationFailed = true
            }
            self.evaluatePendingBackgroundTasks()
        }
    }
    
    /** Called on the delegate of the receiver. Will be called on startup if an applicationContext is available. */
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String : Any]) {
        // Application Context contains printers information so update info about printers
        if applicationContext["printers"] != nil {
            PrinterManager.instance.updatePrinters(printers: applicationContext["printers"] as! [[String : Any]])
        } else if applicationContext["complications"] != nil {
            PanelManager.instance.updateComplications(info: applicationContext["complications"] as! [String : Any])
        } else if applicationContext["complications:content_type"] != nil {
            PanelManager.instance.updateComplicationsContentType(contentType: applicationContext["complications:content_type"] as! String)
        }
        notifyBackgroundTransferStateChanged()
    }
    
    /** Called on the delegate of the receiver. Will be called on startup if the user info finished transferring when the receiver was not running. */
    public func session(_ session: WCSession, didReceiveUserInfo userInfo: [String : Any] = [:]) {
        if userInfo["complications"] != nil {
            PanelManager.instance.updateComplications(info: userInfo["complications"] as! [String : Any])
        }
        notifyBackgroundTransferStateChanged()
    }

    
    /** Called on the delegate of the receiver. Will be called on startup if the file finished transferring when the receiver was not running. The incoming file will be located in the Documents/Inbox/ folder when being delivered. The receiver must take ownership of the file by moving it to another location. The system will remove any content that has not been moved when this delegate method returns. */
    public func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // This means that an image of the camera has been received
        PrinterManager.instance.fileReceived(file: file.fileURL, metadata: file.metadata)
        notifyBackgroundTransferStateChanged()
    }
    
    // MARK: - Private functions

    private func ensureSessionStarted() {
        guard WCSession.isSupported() else {
            print("WatchConnectivity is not supported on this device")
            return
        }
        let defaultSession = WCSession.default
        if session == nil {
            session = defaultSession
            defaultSession.delegate = self
            installSessionObservers(for: defaultSession)
        }
        if defaultSession.activationState == .notActivated && !isActivating {
            isActivating = true
            activationFailed = false
            defaultSession.activate()
        }
    }

    private func installSessionObservers(for session: WCSession) {
        activationStateObservation = session.observe(\.activationState, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.handleActivationStateObserved()
            }
        }
        hasContentPendingObservation = session.observe(\.hasContentPending, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.evaluatePendingBackgroundTasks()
            }
        }
    }

    private func handleActivationStateObserved() {
        guard let session else {
            return
        }
        if session.activationState == .activated {
            isActivating = false
            wasActivated = true
            activationFailed = false
        } else if wasActivated {
            wasActivated = false
            activationFailed = true
        }
        evaluatePendingBackgroundTasks()
    }

    private func notifyBackgroundTransferStateChanged() {
        DispatchQueue.main.async {
            self.evaluatePendingBackgroundTasks()
        }
    }

    private func evaluatePendingBackgroundTasks() {
        let completions = drain.update(status: currentDrainStatus())
        for complete in completions {
            complete()
        }
    }

    private func currentDrainStatus() -> WatchConnectivityTaskDrain.SessionStatus {
        guard WCSession.isSupported() else {
            return .unsupported
        }
        guard let session else {
            return .activating
        }
        switch session.activationState {
        case .activated:
            return .activated(hasContentPending: session.hasContentPending)
        case .inactive:
            return .activationFailed
        case .notActivated:
            return activationFailed ? .activationFailed : .activating
        @unknown default:
            return .activationFailed
        }
    }

    private func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }
    
    fileprivate func requestPrinters(_ session: WCSession, done: (() -> Void)?) {
        // Request list of printers
        session.sendMessage(["printers": ""], replyHandler: { (reply: [String : Any]) in
            // Process response from our request. Update list of printers we received
            PrinterManager.instance.updatePrinters(printers: reply["printers"] as! [[String : Any]])
            done?()
        }) { (error: Error) in
            NSLog("Failed to request printers. Error: \(error)")
            done?()
        }
    }
}
