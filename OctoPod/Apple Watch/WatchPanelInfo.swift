enum WatchPanelInfoRequest {
    static let printerNameKey = "panel_info"
    static let backgroundKey = "background"

    static func payload(printerName: String, isBackground: Bool) -> [String: Any] {
        if isBackground {
            return [printerNameKey: printerName, backgroundKey: true]
        }
        return [printerNameKey: printerName]
    }
}

enum WatchPanelInfo {
    static let errorCodeKey = "errorCode"
    static let printerNotFoundCode = "printer_not_found"

    static func isPrinterNotFound(_ reply: [String: Any]) -> Bool {
        (reply[errorCodeKey] as? String) == printerNotFoundCode
    }

    /// Computes print completion from an OctoPrint `/api/job` `progress` dictionary.
    /// Matches iOS `OctoPrintClient` by overriding OctoPrint's file-byte `completion`
    /// with time-based progress when PrintTimeGenius is installed or explicitly reported
    /// via `printTimeLeftOrigin == "genius"`.
    static func completion(fromProgress progress: [String: Any], printTimeGeniusInstalled: Bool = false) -> Double? {
        let usesPrintTimeGenius = printTimeGeniusInstalled || (progress["printTimeLeftOrigin"] as? String) == "genius"
        if usesPrintTimeGenius,
           let printTime = numericSeconds(progress["printTime"]),
           let leftTime = numericSeconds(progress["printTimeLeft"]),
           printTime >= 0,
           leftTime > 0 {
            return printTime / (printTime + leftTime) * 100
        }
        return progress["completion"] as? Double
    }

    /// Maps the OctoPrint job response to the fields used by both Watch panel fetch paths.
    static func jobFields(fromOctoPrint result: [String: Any], printTimeGeniusInstalled: Bool = false) -> [String: Any] {
        var info: [String: Any] = [:]
        info["state"] = result["state"] as? String
        if let progress = result["progress"] as? [String: Any] {
            info["completion"] = completion(fromProgress: progress, printTimeGeniusInstalled: printTimeGeniusInstalled)
            info["printTime"] = progress["printTime"] as? Int
            info["printTimeLeft"] = progress["printTimeLeft"] as? Int
        }
        return info
    }

    private static func numericSeconds(_ value: Any?) -> Double? {
        if value is Bool {
            return nil
        }
        if let intValue = value as? Int {
            return Double(intValue)
        }
        if let doubleValue = value as? Double, doubleValue.isFinite {
            return doubleValue
        }
        return nil
    }
}
