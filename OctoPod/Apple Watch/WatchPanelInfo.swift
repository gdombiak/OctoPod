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

    /// Maps the OctoPrint job response to the fields used by both Watch panel fetch paths.
    static func jobFields(fromOctoPrint result: [String: Any]) -> [String: Any] {
        var info: [String: Any] = [:]
        info["state"] = result["state"] as? String
        if let progress = result["progress"] as? [String: Any] {
            info["completion"] = progress["completion"] as? Double
            info["printTime"] = progress["printTime"] as? Int
            info["printTimeLeft"] = progress["printTimeLeft"] as? Int
        }
        if let job = result["job"] as? [String: Any], let file = job["file"] as? [String: Any] {
            info["jobFilePath"] = file["path"] as? String ?? file["name"] as? String
            info["jobFileOrigin"] = file["origin"] as? String
        }
        return info
    }
}
