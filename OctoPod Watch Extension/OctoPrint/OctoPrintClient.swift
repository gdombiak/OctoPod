import Foundation
import WatchConnectivity
import WatchKit

class OctoPrintClient {
    
    static let instance = OctoPrintClient()
    
    var octoPrintRESTClient: OctoPrintRESTClient?  // Used in case iOS app is not reachable so Apple Watch with Wifi or LTE can still function (though slower)
    
    func configure() {
        if let printer = PrinterManager.instance.defaultPrinter() {
            octoPrintRESTClient = OctoPrintRESTClient()
            octoPrintRESTClient?.connectToServer(serverURL: PrinterManager.instance.hostname(printer: printer), apiKey: PrinterManager.instance.apiKey(printer: printer), username: PrinterManager.instance.username(printer: printer), password: PrinterManager.instance.password(printer: printer), headers: PrinterManager.instance.headers(printer: printer), preemptive: PrinterManager.instance.preemptive(printer: printer))
        } else {
            octoPrintRESTClient = nil
        }
    }
    
    // MARK: - Printer operations
    
    // Retrieves the current state of the printer. Returned information includes:
    // 1. temperature information (see also Retrieve the current tool state and Retrieve the current bed state)
    // 2. sd state (if available, see also Retrieve the current SD state)
    // 3. general printer state
    func printerState(callback: @escaping (NSObject?, Error?, HTTPURLResponse) -> Void) {
        octoPrintRESTClient?.printerState(callback: callback)
    }

    // MARK: - Job operations
    
    /// Fetch job information and if possible printer state and Palette 2 ping statistics. First attempt to load information
    /// via iOS app and if that fails then fallback to direct HTTP requests. When going via iOS app more information is included
    /// like printer state and Palette 2 ping statistics. Making many HTTP requests seems to be very slow so we only fetch job
    /// information in this case
    func currentJobInfo(isBackground: Bool = false, shouldContinue: @escaping () -> Bool = { true }, callback: @escaping ([String : Any]) -> Void) {
        let restCallback = { (result: NSObject?, error: Error?, response: HTTPURLResponse) in
            guard shouldContinue() else {
                return
            }
            if let error = error {
                callback(["error": error.localizedDescription])
            } else if let result = result as? Dictionary<String, Any> {
                var dict: [String : Any] = [:]
                if let state = result["state"] as? String {
                    dict["state"] = state
                }
                if let progress = result["progress"] as? Dictionary<String, Any> {
                    if let completion = progress["completion"] as? Double {
                        dict["completion"] = completion
                    }
                    if let printTimeLeft = progress["printTimeLeft"] as? Int {
                        dict["printTimeLeft"] = printTimeLeft
                    }
                }
                // Temperature and paused/printing/operation state info is not being fetched
                // It takes a second or more to make each request and the UI would be too slow
                // If app is not available and iOS app is using Wifi or LTE then buttons to pause,
                // resume or cancel and temp information is not avaiable. Might reconsider
                // this stratgy
                callback(dict)
            } else {
                callback(["error": "Unexpected job response data"])
            }
        }
        if let printer = PrinterManager.instance.defaultPrinter() {
            let runDirectHTTPFallback = {
                guard shouldContinue() else {
                    return
                }
                if isBackground {
                    // Use a dedicated client with short timeouts and waitsForConnectivity disabled so
                    // concurrent configure() calls or overlapping tasks cannot restore 16s defaults.
                    let restClient = OctoPrintRESTClient()
                    restClient.connectToServer(
                        serverURL: PrinterManager.instance.hostname(printer: printer),
                        apiKey: PrinterManager.instance.apiKey(printer: printer),
                        username: PrinterManager.instance.username(printer: printer),
                        password: PrinterManager.instance.password(printer: printer),
                        headers: PrinterManager.instance.headers(printer: printer),
                        preemptive: PrinterManager.instance.preemptive(printer: printer)
                    )
                    restClient.timeoutIntervalForRequest = WatchBackgroundRefreshCoordinator.backgroundRequestTimeout
                    restClient.timeoutIntervalForResource = WatchBackgroundRefreshCoordinator.backgroundResourceTimeout
                    restClient.waitsForConnectivity = false
                    restClient.currentJobInfo(callback: restCallback)
                } else if let restClient = self.octoPrintRESTClient, restClient.isConfigured() {
                    restClient.currentJobInfo(callback: restCallback)
                } else {
                    callback(["error": NSLocalizedString("No printer", comment: "")])
                }
            }
            if let session = sessionToiOS() {
                let message = WatchPanelInfoRequest.payload(
                    printerName: PrinterManager.instance.name(printer: printer),
                    isBackground: isBackground
                )
                session.sendMessage(message, replyHandler: { (reply: [String : Any]) in
                    guard shouldContinue() else {
                        return
                    }
                    if WatchPanelInfoRequest.shouldFallbackToDirectHTTP(reply: reply) {
                        NSLog("iOS did not find printer for 'panel_info'; falling back to direct HTTP")
                        runDirectHTTPFallback()
                        return
                    }
                    callback(reply)
                }) { (error: Error) in
                    NSLog("Error asking 'panel_info' with Watch Connectivity Framework. Error: \(error)")
                    // Try making HTTP request instead of using Watch Connectivity Framework that uses the iOS app
                    runDirectHTTPFallback()
                }
            } else {
                NSLog("Using fallback for 'panel_info' since Watch Connectivity Framework is not available.")
                // Try making HTTP request instead of using Watch Connectivity Framework that uses the iOS app
                runDirectHTTPFallback()
            }
        } else {
            callback(["error": NSLocalizedString("No printer", comment: "")])
        }
    }

    func pauseCurrentJob(callback: @escaping (Bool, String?) -> Void) {
        sendJobCommand(
            messageKey: "pause_job",
            directHTTP: { $0.pauseCurrentJob(callback: $1) },
            callback: callback
        )
    }

    func resumeCurrentJob(callback: @escaping (Bool, String?) -> Void) {
        sendJobCommand(
            messageKey: "resume_job",
            directHTTP: { $0.resumeCurrentJob(callback: $1) },
            callback: callback
        )
    }

    func cancelCurrentJob(callback: @escaping (Bool, String?) -> Void) {
        sendJobCommand(
            messageKey: "cancel_job",
            directHTTP: { $0.cancelCurrentJob(callback: $1) },
            callback: callback
        )
    }

    private func sendJobCommand(
        messageKey: String,
        directHTTP: @escaping (OctoPrintRESTClient, @escaping (Bool, Error?, HTTPURLResponse) -> Void) -> Void,
        callback: @escaping (Bool, String?) -> Void
    ) {
        let restCallback: (Bool, Error?, HTTPURLResponse) -> Void = { requested, error, response in
            if let error = error {
                callback(false, error.localizedDescription)
            } else if requested {
                callback(true, nil)
            } else {
                callback(false, "HTTP \(response.statusCode)")
            }
        }
        let sendViaWatchConnectivity: (([String: Any], @escaping ([String: Any]) -> Void, @escaping (Error) -> Void) -> Void)?
        if let session = sessionToiOS() {
            sendViaWatchConnectivity = { message, replyHandler, errorHandler in
                session.sendMessage(message, replyHandler: replyHandler, errorHandler: errorHandler)
            }
        } else {
            sendViaWatchConnectivity = nil
        }
        WatchJobCommandDispatcher.dispatch(
            target: PrinterManager.instance.defaultPrinter(),
            printerName: { PrinterManager.instance.name(printer: $0) },
            messageKey: messageKey,
            noPrinterError: NSLocalizedString("No printer", comment: ""),
            sendViaWatchConnectivity: sendViaWatchConnectivity,
            sendViaDirectHTTP: { targetPrinter in
                // Build a dedicated REST client from the printer captured when the command started
                // so a mid-flight printer switch cannot redirect fallback to a different printer.
                let restClient = self.makeRESTClient(for: targetPrinter)
                guard restClient.isConfigured() else {
                    return false
                }
                directHTTP(restClient, restCallback)
                return true
            },
            callback: callback
        )
    }

    private func makeRESTClient(for printer: [String: Any]) -> OctoPrintRESTClient {
        let restClient = OctoPrintRESTClient()
        restClient.connectToServer(
            serverURL: PrinterManager.instance.hostname(printer: printer),
            apiKey: PrinterManager.instance.apiKey(printer: printer),
            username: PrinterManager.instance.username(printer: printer),
            password: PrinterManager.instance.password(printer: printer),
            headers: PrinterManager.instance.headers(printer: printer),
            preemptive: PrinterManager.instance.preemptive(printer: printer)
        )
        return restClient
    }
    
    // MARK: - Camera operations
    
    func camera_take(url: String, username: String?, password: String?, headers: String?, preemptive: Bool, orientation: Int, cameraId: String, callback: @escaping (Bool, String?) -> Void) {
        if let session = sessionToiOS() {
            var requestDetail = ["url": url, "orientation" : orientation, "cameraId": cameraId] as [String : Any]
            if let username = username {
                requestDetail["username"] = username
            }
            if let password = password {
                requestDetail["password"] = password
            }
            if let headers = headers {
                requestDetail["headers"] = headers
            }
            requestDetail["preemptive"] = preemptive
            requestDetail["width"] = WKInterfaceDevice.current().screenBounds.size.width
            session.sendMessage(["camera_take" : requestDetail], replyHandler: { (reply: [String : Any]) in
                if let error = reply["error"] as? String {
                    if reply["retry"] != nil {
                        // Retry one more time in case it was a transient error
                        session.sendMessage(["camera_take" : requestDetail], replyHandler: { (reply: [String : Any]) in
                            if let error = reply["error"] as? String {
                                // Persistent error so tell that we requested the image and an error happened
                                callback(true, error)
                            } else {
                                // Image was successfully requested this time. It will be be transfered as a file.
                                // WatchSessionManager#session(session: WCSession, didReceive) will be invoked in another thread
                                callback(true, nil)
                            }
                        })
                    } else {
                        // Unrecoverable error so tell that we requested the image and an error happened
                        callback(true, error)
                    }
                } else {
                    // Image was successfully requested. It will be be transfered as a file.
                    // WatchSessionManager#session(session: WCSession, didReceive) will be invoked in another thread
                    callback(true, nil)
                }
            }) { (error: Error) in
                NSLog("Error asking 'camera_take' with Watch Connectivity Framework. Error: \(error)")
                callback(false, error.localizedDescription)
            }
        } else {
            NSLog("Using fallback for 'camera_take' since Watch Connectivity Framework is not available.")
            callback(false, nil)
        }
    }
    
    // MARK: - Private functions
    
    /// Check if we have an active session to the iOS device and the iOS device is reachable
    /// This does not mean that the iOS app is reachable
    fileprivate func sessionToiOS() -> WCSession? {
        if let session = WatchSessionManager.instance.session {
            if session.activationState == .activated && session.isReachable {
                return session
            }
        }
        return nil
    }
}
