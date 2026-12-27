import Foundation

/// Dispatches Watch job commands (`pause_job`, `resume_job`, `cancel_job`) via WatchConnectivity
/// with direct-HTTP fallback, capturing the target printer snapshot at command start so a
/// mid-flight default-printer switch can never redirect fallback to a different printer, and
/// guaranteeing `callback` is always invoked even when no printer or REST client is available.
enum WatchJobCommandDispatcher {
    static func dispatch<Target>(
        target: Target?,
        printerName: (Target) -> String,
        messageKey: String,
        noPrinterError: String,
        sendViaWatchConnectivity: ((_ message: [String: Any], _ replyHandler: @escaping ([String: Any]) -> Void, _ errorHandler: @escaping (Error) -> Void) -> Void)?,
        sendViaDirectHTTP: @escaping (Target) -> Bool,
        callback: @escaping (Bool, String?) -> Void
    ) {
        guard let target else {
            callback(false, noPrinterError)
            return
        }
        let targetName = printerName(target)
        let runDirectHTTPFallback = {
            if !sendViaDirectHTTP(target) {
                callback(false, noPrinterError)
            }
        }
        if let sendViaWatchConnectivity {
            sendViaWatchConnectivity([messageKey: targetName], { reply in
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
