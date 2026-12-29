import Foundation
import UIKit
import AVKit
#if !os(tvOS)
    import SafariServices
#endif

class UIUtils {

    /// UI listeners use this when an OctoPrintClient callback may arrive off the main thread.
    /// Work already on the main thread runs immediately so existing callers stay synchronous.
    static func runOnMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    /// Caller may not be running in Main thread
    static func showAlert(presenter: UIViewController, title: String, message: String, done: (() -> Void)?) {
        // We are not always on the main thread so present dialog on main thread to prevent crashes
        DispatchQueue.main.async {
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("Dismiss", comment: ""), style: .default, handler: { (UIAlertAction) -> Void in
                // Execute done block on dismiss
                done?()
            }))
            presenter.present(alert, animated: true) { () -> Void in
                // Nothing to do here
            }
        }
    }
    
    /// Caller may not be running in Main thread
    static func showAlertLinkMore(presenter: UIViewController, title: String, message: String, moreURL: URL, done: (() -> Void)?) {
        // We are not always on the main thread so present dialog on main thread to prevent crashes
        DispatchQueue.main.async {
            let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("Dismiss", comment: ""), style: .default, handler: { (UIAlertAction) -> Void in
                // Execute done block on dismiss
                done?()
            }))
            #if !os(tvOS)
            alert.addAction(UIAlertAction(title: NSLocalizedString("Learn More", comment: ""), style: .default, handler: { (UIAlertAction) -> Void in
                let vc = SFSafariViewController(url: moreURL)
                presenter.present(vc, animated: false, completion: done)
            }))
            #endif
            presenter.present(alert, animated: true) { () -> Void in
                // Nothing to do here
            }
        }
    }
    
    /// Caller MUST be running in Main thread
    static func showConfirm(presenter: UIViewController, message: String, yes: @escaping (UIAlertAction) -> Void, no: @escaping (UIAlertAction) -> Void) {
        let alert = UIAlertController(title: NSLocalizedString("Confirm", comment: ""), message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NSLocalizedString("Yes", comment: ""), style: .default, handler: yes))
        // Use default style and not cancel style for NO so it appears on the right
        alert.addAction(UIAlertAction(title: NSLocalizedString("No", comment: ""), style: .default, handler: no))
        presenter.present(alert, animated: true) { () -> Void in
            // Nothing to do here
        }
    }
    
    /// Portrait-axis screen size from orientation-dependent `UIScreen` bounds.
    /// `height` is the long edge, `width` is the short edge.
    static func cameraPortraitScreenDimensions(from bounds: CGRect) -> (height: CGFloat, width: CGFloat) {
        (max(bounds.width, bounds.height), min(bounds.width, bounds.height))
    }

    /// Give camera controls a usable scroll area in short windows while preserving
    /// the preferred camera height when both fit.
    static func reserveCameraControlsHeight(_ controls: UIView, in view: UIView) {
        let safeArea = view.safeAreaLayoutGuide
        let minimum = UILayoutGuide()
        view.addLayoutGuide(minimum)

        let preferredHeight = minimum.heightAnchor.constraint(equalToConstant: 220)
        preferredHeight.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            minimum.topAnchor.constraint(equalTo: safeArea.topAnchor),
            minimum.leadingAnchor.constraint(equalTo: safeArea.leadingAnchor),
            minimum.widthAnchor.constraint(equalToConstant: 0),
            minimum.heightAnchor.constraint(lessThanOrEqualTo: safeArea.heightAnchor, multiplier: 0.65),
            preferredHeight,
            controls.heightAnchor.constraint(greaterThanOrEqualTo: minimum.heightAnchor)
        ])
    }

    /// Camera container heights for the Panel and Move camera panes.
    ///
    /// Known iPhone and iPad sizes keep their hand-tuned tuples. Unknown iPhones
    /// use `portraitWidth` × 3/4 and × 9/16, rounded half away from zero;
    /// landscape stays 0. Unknown iPads stay on an iPad policy (aspect portrait,
    /// established landscape bands). Idiom is required so a tall iPhone cannot
    /// enter an iPad branch.
    ///
    /// `portraitWidth` is the portrait short side of the screen (the camera
    /// spans full view width). It is not read from the camera view because this
    /// is called from `viewDidLoad`, before layout.
    static func calculateCameraHeightConstraints(
        screenHeight: CGFloat,
        portraitWidth: CGFloat? = nil,
        idiom: UIUserInterfaceIdiom = UIDevice.current.userInterfaceIdiom
    ) -> (cameraHeight4_3ConstraintPortrait: CGFloat, cameraHeight4_3ConstraintLandscape: CGFloat, camera16_9HeightConstraintPortrait: CGFloat, cameral16_9HeightConstraintLandscape: CGFloat){
        // LiveActivities do not work on Mac (app will crash) so skip if running on mac
        if ProcessInfo.processInfo.isMacCatalystApp {
            // Running on Mac
            return (624, 624, 624, 624)
        }

        switch idiom {
        case .phone:
            if let known = knownIPhoneCameraHeightConstraints(screenHeight: screenHeight) {
                return known
            }
            return unknownIPhoneCameraHeightConstraints(portraitWidth: resolvedPortraitWidth(portraitWidth))
        case .pad:
            if let known = knownIPadCameraHeightConstraints(screenHeight: screenHeight) {
                return known
            }
            return unknownIPadCameraHeightConstraints(portraitWidth: resolvedPortraitWidth(portraitWidth))
        default:
            // This file is compiled for tvOS/widget targets that do not call it.
            // Keep the historical height-only table so unused targets are unchanged.
            return historicalHeightOnlyCameraHeightConstraints(screenHeight: screenHeight)
        }
    }

    /// Hand-tuned iPhone tuples. SE/5 (`<= 568`) is a compact-screen policy, not aspect math.
    private static func knownIPhoneCameraHeightConstraints(screenHeight: CGFloat) -> (cameraHeight4_3ConstraintPortrait: CGFloat, cameraHeight4_3ConstraintLandscape: CGFloat, camera16_9HeightConstraintPortrait: CGFloat, cameral16_9HeightConstraintLandscape: CGFloat)? {
        if screenHeight <= 568 {
            // iPhone 5, 5s, 5c, SE (and older models)
            return (183, 0, 183, 0)
        } else if screenHeight == 667 {
            // iPhone 6, 6s, 7, 8 , SE 3rd gen
            return (281, 0, 211, 0)
        } else if screenHeight == 736 {
            // iPhone 7/8 Plus
            return (311, 0, 233, 0)
        } else if screenHeight == 812 {
            // iPhone X, Xs
            return (281, 0, 211, 0)
        } else if screenHeight == 844 {
            // iPhone 12, 12 Pro and 14
            return (292, 0, 219, 0)
        } else if screenHeight == 852 {
            // iPhone 14 Pro, 16
            return (295, 0, 222, 0)
        } else if screenHeight == 874 {
            // iPhone 16 Pro
            return (302, 0, 226, 0)
        } else if screenHeight == 896 {
            // iPhone Xr, Xs Max
            return (311, 0, 233, 0)
        } else if screenHeight == 926 {
            // iPhone 12 Pro Max, 14 Plus
            return (321, 0, 241, 0)
        } else if screenHeight == 932 {
            // iPhone 14 Pro Max, 16 Plus
            return (322, 0, 242, 0)
        } else if screenHeight == 956 {
            // iPhone 16 Pro Max
            return (330, 0, 247, 0)
        }
        return nil
    }

    /// Hand-tuned iPad tuples, including the 12.9" and 13" height bands.
    private static func knownIPadCameraHeightConstraints(screenHeight: CGFloat) -> (cameraHeight4_3ConstraintPortrait: CGFloat, cameraHeight4_3ConstraintLandscape: CGFloat, camera16_9HeightConstraintPortrait: CGFloat, cameral16_9HeightConstraintLandscape: CGFloat)? {
        if screenHeight == 1024 {
            // iPad (9.7-inch)
            return (575, 348, 432, 348)
        } else if screenHeight == 1080 {
            // iPad (7th generation) (2019)
            return (607, 414, 457, 414)
        } else if screenHeight == 1112 {
            // iPad (10.5-inch)
            return (619, 414, 469, 414)
        } else if screenHeight == 1133 {
            // iPad Mini (6th generation), iPad Mini A17Pro
            return (558, 348, 419, 348)
        } else if screenHeight == 1180 {
            // iPad Air (4th Gen) (2020), iPad Air 11-inch M2, iPad 10th gen
            return (615, 414, 461, 414)
        } else if screenHeight == 1194 {
            // iPad Pro (11 inch)
            return (626, 414, 469, 414)
        } else if screenHeight == 1210 {
            // iPad Pro (11 inch M4)
            return (626, 414, 468, 414)
        } else if screenHeight >= 1366 && screenHeight < 1376 {
            // iPad (12.9-inch), iPad Air 13-inch M2
            return (768, 604, 576, 604)
        } else if screenHeight >= 1376 {
            // iPad (13-inch M4)
            return (774, 604, 580, 604)
        }
        return nil
    }

    /// Pre-idiom height table, used only for non-phone/non-pad idioms.
    private static func historicalHeightOnlyCameraHeightConstraints(screenHeight: CGFloat) -> (cameraHeight4_3ConstraintPortrait: CGFloat, cameraHeight4_3ConstraintLandscape: CGFloat, camera16_9HeightConstraintPortrait: CGFloat, cameral16_9HeightConstraintLandscape: CGFloat) {
        if let phone = knownIPhoneCameraHeightConstraints(screenHeight: screenHeight) {
            return phone
        }
        if let pad = knownIPadCameraHeightConstraints(screenHeight: screenHeight) {
            return pad
        }
        return (281, 0, 211, 0)
    }

    /// Unknown iPhone: fill the portrait camera width at 4:3 / 16:9. Landscape stays 0.
    /// Rounding is half away from zero (`toNearestOrAwayFromZero`).
    private static func unknownIPhoneCameraHeightConstraints(portraitWidth: CGFloat) -> (cameraHeight4_3ConstraintPortrait: CGFloat, cameraHeight4_3ConstraintLandscape: CGFloat, camera16_9HeightConstraintPortrait: CGFloat, cameral16_9HeightConstraintLandscape: CGFloat) {
        let height4By3 = roundedAspectHeight(width: portraitWidth, heightOverWidth: 3.0 / 4.0)
        let height16By9 = roundedAspectHeight(width: portraitWidth, heightOverWidth: 9.0 / 16.0)
        return (height4By3, 0, height16By9, 0)
    }

    /// Unknown iPad: aspect-based portrait; landscape uses the established 348 / 414 / 604 bands.
    /// Not `portraitWidth - 420`, which does not match later tuned iPads.
    private static func unknownIPadCameraHeightConstraints(portraitWidth: CGFloat) -> (cameraHeight4_3ConstraintPortrait: CGFloat, cameraHeight4_3ConstraintLandscape: CGFloat, camera16_9HeightConstraintPortrait: CGFloat, cameral16_9HeightConstraintLandscape: CGFloat) {
        let height4By3 = roundedAspectHeight(width: portraitWidth, heightOverWidth: 3.0 / 4.0)
        let height16By9 = roundedAspectHeight(width: portraitWidth, heightOverWidth: 9.0 / 16.0)
        let landscape = iPadLandscapeCameraHeightBand(portraitWidth: portraitWidth)
        return (height4By3, landscape, height16By9, landscape)
    }

    private static func iPadLandscapeCameraHeightBand(portraitWidth: CGFloat) -> CGFloat {
        if portraitWidth <= 768 {
            return 348
        } else if portraitWidth < 1024 {
            return 414
        } else {
            return 604
        }
    }

    private static func roundedAspectHeight(width: CGFloat, heightOverWidth: CGFloat) -> CGFloat {
        (width * heightOverWidth).rounded(.toNearestOrAwayFromZero)
    }

    private static func resolvedPortraitWidth(_ portraitWidth: CGFloat?) -> CGFloat {
        if let portraitWidth = portraitWidth, portraitWidth > 0 {
            return portraitWidth
        }
        let bounds = UIScreen.main.bounds
        return min(bounds.width, bounds.height)
    }
    
    static func dateToString(date: Date?, dateStyle: DateFormatter.Style = .medium, timeStyle: DateFormatter.Style = .medium) -> String {
        if let dateToConvert = date {
            return DateFormatter.localizedString(from: dateToConvert, dateStyle: dateStyle, timeStyle: timeStyle)
        }
        return ""
    }
    
    /// Converts number of seconds into a string that represents aproximate time (e.g. About 23h 10m)
    static func secondsToEstimatedPrintTime(seconds: Double?) -> String {
        if seconds == nil || seconds == 0 {
            return ""
        }
        let duration = TimeInterval(Int(seconds!))
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .brief
        formatter.includesApproximationPhrase = true
        formatter.allowedUnits = [ .day, .hour, .minute ]
        return formatter.string(from: duration)!
    }
    
    /// Converts number of seconds into a string that represents time (e.g. 23h 10m)
    /// - parameter seconds: seconds since print started
    static func secondsToPrintTime(seconds: Int) -> String {
        let duration = TimeInterval(seconds)
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .brief
        formatter.allowedUnits = [ .day, .hour, .minute, .second ]
        formatter.zeroFormattingBehavior = [ .default ]
        return formatter.string(from: duration)!
    }
    
    /// Return estimated time based on number of estimated seconds to completion
    /// - parameter seconds: estimated number of seconds to complection
    static func secondsToTimeLeft(seconds: Int, includesApproximationPhrase: Bool, ifZero: String) -> String {
        if seconds == 0 {
            return ifZero
        } else if seconds < 0 {
            // Should never happen but an OctoPrint plugin is returning negative values
            // so return 'Unknown' when this happens
            return NSLocalizedString("Unknown", comment: "ETA is Unknown")
        }
        let duration = TimeInterval(seconds)
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .brief
        formatter.includesApproximationPhrase = includesApproximationPhrase
        formatter.allowedUnits = [ .day, .hour, .minute ]
        return formatter.string(from: duration)!
    }
    
    /// Return estimated complection date based on number of estimated seconds to completion
    /// - parameter seconds: estimated number of seconds to complection
    static func secondsToETA(seconds: Int) -> String {
        if seconds == 0 {
            return ""
        } else if seconds < 0 {
            // Should never happen but an OctoPrint plugin is returning negative values
            // so return 'Unknown' when this happens
            return NSLocalizedString("Unknown", comment: "ETA is Unknown")
        }
        
        let calendar = Calendar.current
        let now = Date()
        if let etaDate = calendar.date(byAdding: .second, value: seconds, to: now) {
            let formatter = DateFormatter()
            if Calendar.current.isDate(now, inSameDayAs:etaDate) {
                // Same day so just show hour
                formatter.dateStyle = .none
                formatter.timeStyle = .short
            } else {
                // Show short version of date and hour
                formatter.dateStyle = .short
                formatter.timeStyle = .short
            }
            return formatter.string(from: etaDate)
        } else {
            NSLog("Failed to create ETA date")
            return ""
        }
    }
    
    static func isHLS(url: String) -> Bool {
        return url.hasSuffix(".m3u8")
    }
    
    static func getAVAssetResourceLoaderDelegate(username: String, password: String) -> AVAssetResourceLoaderDelegate {
        return ResourceLoadingDelegate(username: username, password: password)
    }    
}

extension CGImage {
    var averageLuminance: Int? {
        get {
            guard let imageData = self.dataProvider?.data else { return nil }
            guard let ptr = CFDataGetBytePtr(imageData) else { return nil }
            let length = CFDataGetLength(imageData)
            var totalPixels = 0
            var totalLuminance = 0
            for i in stride(from: 0, to: length, by: 4) {
                let r = ptr[i]
                let g = ptr[i + 1]
                let b = ptr[i + 2]
                let luminance = (0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b))
                totalPixels += 1
                totalLuminance += Int(luminance)
            }
            return (totalLuminance / totalPixels)
        }
    }
}

extension UIImage {
    func luminanceBelow(threshold: Int) -> Bool? {
        if let avgLuminance = self.cgImage?.averageLuminance {
            return avgLuminance < threshold
        }
        return nil
    }

    func resizeWithWidth(width: CGFloat) -> UIImage? {
        let imageView = UIImageView(frame: CGRect(origin: .zero, size: CGSize(width: width, height: CGFloat(ceil(width/size.width * size.height)))))
        imageView.contentMode = .scaleAspectFit
        imageView.image = self
        UIGraphicsBeginImageContextWithOptions(imageView.bounds.size, false, scale)
        guard let context = UIGraphicsGetCurrentContext() else { return nil }
        imageView.layer.render(in: context)
        guard let result = UIGraphicsGetImageFromCurrentImageContext() else { return nil }
        UIGraphicsEndImageContext()
        return result
    }
}

extension Date {
    func timeAgoDisplay() -> String {
        let secondsAgo = Int(Date().timeIntervalSince(self))
        let minute = 60
        let hour = 60 * minute
        let day = 24 * hour
        let week = 7 * day
        if secondsAgo < minute {
            return String(format: NSLocalizedString("seconds ago", comment: ""), secondsAgo)
        }
            
        else if secondsAgo < hour {
            let minutes = secondsAgo / minute
            return minutes == 1 ? NSLocalizedString("1 minute ago", comment: "") : String(format: NSLocalizedString("minutes ago", comment: ""), minutes)
        }
        else if secondsAgo < day {
            let hours = secondsAgo / hour
            return hours == 1 ? NSLocalizedString("1 hour ago", comment: "") : String(format: NSLocalizedString("hours ago", comment: ""), hours)
        }
        else if secondsAgo < week {
            let days = secondsAgo / day
            return days == 1 ? NSLocalizedString("1 day ago", comment: "") : String(format: NSLocalizedString("days ago", comment: ""), days)
        }
        let weeks = secondsAgo / week
        return weeks == 1 ? NSLocalizedString("1 week ago", comment: "") :  String(format: NSLocalizedString("weeks ago", comment: ""), weeks)
    }
}

extension Array {
    public subscript(safeIndex index: Int) -> Element? {
        guard index >= 0, index < endIndex else {
            return nil
        }

        return self[index]
    }
}

/// Custom AVAssetResourceLoaderDelegate for handing authentication
class ResourceLoadingDelegate:NSObject, AVAssetResourceLoaderDelegate {
    let username: String
    let password: String
    
    init(username: String, password: String) {
        self.username = username
        self.password = password
    }
    
    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForResponseTo authenticationChallenge: URLAuthenticationChallenge) -> Bool {
        if let sender = authenticationChallenge.sender {
            if authenticationChallenge.previousFailureCount > 0 {
                sender.cancel(authenticationChallenge)
                return false
            } else {
                let credential = URLCredential(user: username, password: password, persistence: .forSession)
                sender.use(credential, for: authenticationChallenge)
                return true
            }
        }
        return false
    }
}

extension Data {

    /// Get the current directory
    ///
    /// - Returns: the Current directory in NSURL
    func getDocumentsDirectory() -> NSString {
        let paths = NSSearchPathForDirectoriesInDomains(.documentDirectory, .userDomainMask, true)
        let documentsDirectory = paths[0]
        return documentsDirectory as NSString
    }

    /// Data into file
    ///
    /// - Parameters:
    ///   - fileName: the Name of the file you want to write
    /// - Returns: Returns the URL where the new file is located in NSURL
    func dataToFile(fileName: String) -> NSURL? {

        // Make a constant from the data
        let data = self

        // Make the file path (with the filename) where the file will be loacated after it is created
        let filePath = getDocumentsDirectory().appendingPathComponent(fileName)

        do {
            // Write the file from data into the filepath (if there will be an error, the code jumps to the catch block below)
            try data.write(to: URL(fileURLWithPath: filePath))

            // Returns the URL where the new file is located in NSURL
            return NSURL(fileURLWithPath: filePath)

        } catch {
            // Prints the localized description of the error from the do block
            print("Error writing the file: \(error.localizedDescription)")
        }

        // Returns nil if there was an error in the do-catch -block
        return nil

    }

}
