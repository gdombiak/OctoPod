import Foundation

/// Dispatches Watch job commands (`pause_job`, `resume_job`, `cancel_job`) via WatchConnectivity
/// with direct-HTTP fallback, guaranteeing `callback` is always invoked even when no default
/// printer or configured direct REST client is available.
enum WatchJobCommandDispatcher {
    static func dispatch(
        printerName: String?,
        messageKey: String,
        noPrinterError: String,
        sendViaWatchConnectivity: ((_ message: [String: Any], _ replyHandler: @escaping ([String: Any]) -> Void, _ errorHandler: @escaping (Error) -> Void) -> Void)?,
        sendViaDirectHTTP: @escaping () -> Bool,
        callback: @escaping (Bool, String?) -> Void
    ) {
        guard let printerName else {
            callback(false, noPrinterError)
            return
        }
        let runDirectHTTPFallback = {
            if !sendViaDirectHTTP() {
                callback(false, noPrinterError)
            }
        }
        if let sendViaWatchConnectivity {
            sendViaWatchConnectivity([messageKey: printerName], { reply in
                if let error = reply["error"] as? String {
                    callback(false, error)
                } else {
                    callback(true, nil)
                }
            }, { error in
                NSLog("Error asking '\(messageKey)' with Watch Connectivity Framework. Error: \(error)")
                // Try making HTTP request instead of using Watch Connectivity Framework that uses the iOS app
                runDirectHTTPFallback()
            })
        } else {
            NSLog("Using fallback for '\(messageKey)' since Watch Connectivity Framework is not available.")
            // Try making HTTP request instead of using Watch Connectivity Framework that uses the iOS app
            runDirectHTTPFallback()
        }
    }
}
