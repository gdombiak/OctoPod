import Foundation
import UIKit

class PrinterUtils {
    
    /// Returns true if event indicates that printer is operational. It may or may not be printing
    static func isOperational(event: CurrentStateEvent?) -> Bool {
        if let operational = event?.operational {
            return operational
        }
        return false
    }
    
    /// Returns true if event indicates that printer is operational and is currently running a print job. Printer could be pausing or paused and still return true
    static func isPrinting(event: CurrentStateEvent?) -> Bool {
        if let operational = event?.operational, let progress = event?.progressCompletion {
            return operational && progress > 0 && progress < 100
        }
        return false
    }
    
    static func isValidURL(inputURL: String) -> Bool {
        let trimmed = inputURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == inputURL,
              let url = URLUtils.httpBaseURL(from: inputURL),
              URLUtils.webSocketURL(from: inputURL) != nil else {
            return false
        }
        let detector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        guard let match = detector.firstMatch(in: inputURL, options: [], range: NSRange(location: 0, length: inputURL.utf16.count)),
              match.range.length == inputURL.utf16.count else {
            return false
        }
        return UIApplication.shared.canOpenURL(url)
    }

    static func normalizedValidURL(inputURL: String) -> String? {
        let normalized = URLUtils.normalizePrinterHostname(inputURL)
        guard !normalized.isEmpty, isValidURL(inputURL: normalized) else {
            return nil
        }
        return normalized
    }

}
