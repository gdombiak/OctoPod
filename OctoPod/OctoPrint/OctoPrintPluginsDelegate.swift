import Foundation

/// Callbacks may arrive on any thread. Each listener decides whether its work must hop to the main thread.
protocol OctoPrintPluginsDelegate: AnyObject {
    
    /// Notification sent by plugin via websockets
    /// - parameter plugin: identifier of the OctoPrint plugin
    /// - parameter data: whatever JSON data structure sent by the plugin
    ///
    /// Example: {data: {isPSUOn: false, hasGPIO: true}, plugin: "psucontrol"}
    func pluginMessage(plugin: String, data: NSDictionary)
}
