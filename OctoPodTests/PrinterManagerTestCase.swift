import XCTest
import CoreData
import UIKit
@testable import OctoPod

class PrinterManagerTestCase: XCTestCase {
    struct PrinterState {
        let defaultPrinter: Bool
        let hostname: String
        let recordName: String?
    }

    enum TestSaveError: Error { case forced }

    final class FailingSaveContext: NSManagedObjectContext, @unchecked Sendable {
        override func save() throws { throw TestSaveError.forced }
    }

    private static var cachedManagedObjectModel: NSManagedObjectModel?

    /// Reuse the host app's managed object model so Core Data does not register
    /// a fresh duplicate `OctoPod.momd` per test case and spam entity collisions.
    static func sharedManagedObjectModel() throws -> NSManagedObjectModel {
        if let appModel = (UIApplication.shared.delegate as? AppDelegate)?.persistentContainer.managedObjectModel {
            return appModel
        }
        if let cachedManagedObjectModel {
            return cachedManagedObjectModel
        }
        let modelURL = try XCTUnwrap(Bundle(for: Printer.self).url(forResource: "OctoPod", withExtension: "momd"))
        let model = try XCTUnwrap(NSManagedObjectModel(contentsOf: modelURL))
        cachedManagedObjectModel = model
        return model
    }

    var persistentContainer: NSPersistentContainer!
    var printerManager: PrinterManager!

    override func setUpWithError() throws {
        let model = try Self.sharedManagedObjectModel()
        persistentContainer = NSPersistentContainer(name: "OctoPod", managedObjectModel: model)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        persistentContainer.persistentStoreDescriptions = [description]
        let loaded = expectation(description: "in-memory store loaded")
        persistentContainer.loadPersistentStores { _, error in
            XCTAssertNil(error)
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 5)
        persistentContainer.viewContext.automaticallyMergesChangesFromParent = true
        persistentContainer.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        printerManager = PrinterManager(managedObjectContext: persistentContainer.viewContext, persistentContainer: persistentContainer)
    }

    override func tearDownWithError() throws {
        dismissLeakedTestWindows()
        persistentContainer = nil
        printerManager = nil
    }

    /// Hidden test windows do not always deliver `viewWillDisappear`, so camera
    /// retries can keep hitting leftover printer hostnames after the test ends.
    /// Stop those streams, then drop the test windows.
    private func dismissLeakedTestWindows() {
        drainMainQueue()
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        for window in windows {
            dismissTestWindow(window)
        }
        (UIApplication.shared.delegate as? AppDelegate)?.octoprintClient.disconnectFromServer()
    }

    /// Stop cameras while the test window still owns them. Clearing the root
    /// controller first leaves the MJPEG callbacks alive and retrying.
    func dismissTestWindow(_ window: UIWindow) {
        // SceneDelegate owns the host window. AppDelegate.window stays nil.
        let hostWindows = UIApplication.shared.connectedScenes.compactMap { scene in
            (scene.delegate as? SceneDelegate)?.window
        }
        guard !hostWindows.contains(where: { $0 === window }) else { return }
        drainMainQueue()
        Self.stopCameras(in: window)
        window.rootViewController?.dismiss(animated: false)
        window.rootViewController = nil
        window.isHidden = true
    }

    @nonobjc static func stopCameras(in window: UIWindow) {
        var stopped: Set<ObjectIdentifier> = []
        stopCameras(in: window.rootViewController, stopped: &stopped)
        stopCameras(in: window, stopped: &stopped)
    }

    @nonobjc static func stopCameras(in root: UIViewController?) {
        var stopped: Set<ObjectIdentifier> = []
        stopCameras(in: root, stopped: &stopped)
    }

    /// Camera pages are installed on the next main-queue turn, and a popped
    /// dashboard can keep streaming after it leaves the navigation stack.
    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }

    private static func stopCameras(in root: UIViewController?, stopped: inout Set<ObjectIdentifier>) {
        guard let root else { return }
        if let camera = root as? CameraEmbeddedViewController {
            stopCamera(camera, stopped: &stopped)
        }
        if let dashboard = root as? PrintersDashboardViewController {
            for camera in dashboard.cameraEmbeddedViewControllers {
                stopCamera(camera, stopped: &stopped)
            }
        }
        if let cameras = root as? CamerasViewController {
            stopCamera(cameras.currentEmbeddedCamera(), stopped: &stopped)
        }
        if let panel = root as? PanelViewController {
            stopCamera(panel.camerasViewController?.currentEmbeddedCamera(), stopped: &stopped)
        }
        if let fullScreen = root as? PrinterFullScreenCameraViewController {
            stopCamera(fullScreen.camerasViewController?.currentEmbeddedCamera(), stopped: &stopped)
        }
        if let tabs = root as? UITabBarController {
            for controller in tabs.viewControllers ?? [] {
                stopCameras(in: controller, stopped: &stopped)
            }
        }
        if let navigation = root as? UINavigationController {
            for controller in navigation.viewControllers {
                stopCameras(in: controller, stopped: &stopped)
            }
        }
        stopCameras(in: root.presentedViewController, stopped: &stopped)
        for child in root.children {
            stopCameras(in: child, stopped: &stopped)
        }
    }

    private static func stopCameras(in view: UIView, stopped: inout Set<ObjectIdentifier>) {
        var responder: UIResponder? = view
        while let current = responder {
            if let camera = current as? CameraEmbeddedViewController {
                stopCamera(camera, stopped: &stopped)
                break
            }
            if let dashboard = current as? PrintersDashboardViewController {
                for camera in dashboard.cameraEmbeddedViewControllers {
                    stopCamera(camera, stopped: &stopped)
                }
            }
            responder = current.next
        }
        for subview in view.subviews {
            stopCameras(in: subview, stopped: &stopped)
        }
    }

    private static func stopCamera(_ camera: CameraEmbeddedViewController?, stopped: inout Set<ObjectIdentifier>) {
        guard let camera else { return }
        let identifier = ObjectIdentifier(camera)
        guard stopped.insert(identifier).inserted else { return }
        camera.maxRetries = 0
        camera.stopRenderingPrinter()
        camera.destroy()
    }

    func insertPrinter(defaultPrinter: Bool, hostname: String) throws -> NSManagedObjectID {
        let printer = NSEntityDescription.insertNewObject(forEntityName: "Printer", into: persistentContainer.viewContext) as! Printer
        printer.name = "Test printer"
        printer.hostname = hostname
        printer.defaultPrinter = defaultPrinter
        try persistentContainer.viewContext.save()
        return printer.objectID
    }

    func fetchPrinterState(id: NSManagedObjectID) throws -> PrinterState {
        let context = printerManager.newPrivateContext(writer: "test.fetch")
        var result: PrinterState?
        var caughtError: Error?
        context.performAndWait {
            do {
                let printer = try context.existingObject(with: id) as! Printer
                result = PrinterState(defaultPrinter: printer.defaultPrinter, hostname: printer.hostname, recordName: printer.recordName)
            } catch {
                caughtError = error
            }
        }
        if let caughtError { throw caughtError }
        guard let result else { throw NSError(domain: "OctoPodTests", code: 2) }
        return result
    }

    func freshPrinterID(named name: String) throws -> NSManagedObjectID {
        let context = printerManager.newPrivateContext(writer: "test.fetchPrinter")
        var result: NSManagedObjectID?
        context.performAndWait {
            let request = NSFetchRequest<Printer>(entityName: "Printer")
            request.predicate = NSPredicate(format: "name = %@", name)
            result = try? context.fetch(request).first?.objectID
        }
        guard let result else { throw NSError(domain: "OctoPodTests", code: 2) }
        return result
    }

    func freshPrinterNamesInOrder() throws -> [String] {
        let context = printerManager.newPrivateContext(writer: "test.fetchOrder")
        var names: [String] = []
        context.performAndWait {
            let request = NSFetchRequest<Printer>(entityName: "Printer")
            request.sortDescriptors = [NSSortDescriptor(key: "position", ascending: true)]
            names = (try? context.fetch(request).map(\.name)) ?? []
        }
        return names
    }

    func freshPrinterState(id: NSManagedObjectID) throws -> (name: String, hostname: String, includeInDashboard: Bool, hideCamera: Bool, defaultPrinter: Bool, recordName: String?, iCloudUpdate: Bool, sdSupport: Bool, psuControlInstalled: Bool, position: Int16) {
        let context = printerManager.newPrivateContext(writer: "test.fetchPrinterState")
        var state: (name: String, hostname: String, includeInDashboard: Bool, hideCamera: Bool, defaultPrinter: Bool, recordName: String?, iCloudUpdate: Bool, sdSupport: Bool, psuControlInstalled: Bool, position: Int16)?
        context.performAndWait {
            if let printer = try? context.existingObject(with: id) as? Printer {
                state = (printer.name, printer.hostname, printer.includeInDashboard, printer.hideCamera, printer.defaultPrinter, printer.recordName, printer.iCloudUpdate, printer.sdSupport, printer.psuControlInstalled, printer.position)
            }
        }
        return try XCTUnwrap(state)
    }

    @discardableResult
    func insertMultiCamera(
        in context: NSManagedObjectContext,
        printerID: NSManagedObjectID,
        index: Int16 = 1,
        name: String,
        cameraURL: String = "http://camera.local/stream",
        cameraOrientation: Int16 = 0,
        streamRatio: String = "16:9"
    ) -> MultiCamera {
        let printer = context.object(with: printerID) as! Printer
        let camera = NSEntityDescription.insertNewObject(forEntityName: "MultiCamera", into: context) as! MultiCamera
        camera.index_id = index
        camera.name = name
        camera.cameraURL = cameraURL
        camera.cameraOrientation = cameraOrientation
        camera.streamRatio = streamRatio
        camera.printer = printer
        return camera
    }

    /// Test-only fixture helper that inserts and persists a `MultiCamera` via `saveObject`.
    /// Useful for populating initial camera state or deliberately seeding duplicate rows.
    @discardableResult
    func seedMultiCamera(
        in context: NSManagedObjectContext,
        printerID: NSManagedObjectID,
        index: Int16 = 1,
        name: String,
        cameraURL: String = "http://camera.local/stream",
        cameraOrientation: Int16 = 0,
        streamRatio: String = "16:9",
        using manager: PrinterManager? = nil
    ) -> Bool {
        let camera = insertMultiCamera(
            in: context,
            printerID: printerID,
            index: index,
            name: name,
            cameraURL: cameraURL,
            cameraOrientation: cameraOrientation,
            streamRatio: streamRatio
        )
        return (manager ?? printerManager).saveObject(camera, context: context)
    }

    /// Test-only fixture helper that inserts and persists an `EnclosureInput` via `saveObject`.
    @discardableResult
    func seedEnclosureInput(
        in context: NSManagedObjectContext,
        printerID: NSManagedObjectID,
        index: Int16,
        type: String = "temperature",
        label: String,
        useFahrenheit: Bool = false,
        using manager: PrinterManager? = nil
    ) -> Bool {
        let printer = context.object(with: printerID) as! Printer
        let input = NSEntityDescription.insertNewObject(forEntityName: "EnclosureInput", into: context) as! EnclosureInput
        input.index_id = index
        input.type = type
        input.label = label
        input.use_fahrenheit = useFahrenheit
        input.printer = printer
        return (manager ?? printerManager).saveObject(input, context: context)
    }

    /// Test-only fixture helper that inserts and persists an `EnclosureOutput` via `saveObject`.
    @discardableResult
    func seedEnclosureOutput(
        in context: NSManagedObjectContext,
        printerID: NSManagedObjectID,
        index: Int16,
        type: String = "regular",
        label: String,
        using manager: PrinterManager? = nil
    ) -> Bool {
        let printer = context.object(with: printerID) as! Printer
        let output = NSEntityDescription.insertNewObject(forEntityName: "EnclosureOutput", into: context) as! EnclosureOutput
        output.index_id = index
        output.type = type
        output.label = label
        output.printer = printer
        return (manager ?? printerManager).saveObject(output, context: context)
    }

    /// Test-only fixture helper that inserts and persists a `BLTouch` row via `saveObject`.
    @discardableResult
    func seedBLTouch(
        in context: NSManagedObjectContext,
        printerID: NSManagedObjectID,
        cmdProbeUp: String = "M280 P0 S90",
        cmdProbeDown: String = "M280 P0 S10",
        cmdSelfTest: String = "M280 P0 S120",
        cmdReleaseAlarm: String = "M280 P0 S160",
        cmdProbeBed: String = "G29",
        cmdSaveSettings: String = "M500",
        using manager: PrinterManager? = nil
    ) -> Bool {
        let printer = context.object(with: printerID) as! Printer
        let blTouch = NSEntityDescription.insertNewObject(forEntityName: "BLTouch", into: context) as! BLTouch
        blTouch.cmdProbeUp = cmdProbeUp
        blTouch.cmdProbeDown = cmdProbeDown
        blTouch.cmdSelfTest = cmdSelfTest
        blTouch.cmdReleaseAlarm = cmdReleaseAlarm
        blTouch.cmdProbeBed = cmdProbeBed
        blTouch.cmdSaveSettings = cmdSaveSettings
        blTouch.printer = printer
        return (manager ?? printerManager).saveObject(blTouch, context: context)
    }

    func multiCamera(named name: String) throws -> MultiCamera {
        guard let camera = try multiCameras(named: name).first else {
            throw NSError(domain: "OctoPodTests", code: 1)
        }
        return camera
    }

    func multiCameras(named name: String) throws -> [MultiCamera] {
        let request = NSFetchRequest<MultiCamera>(entityName: "MultiCamera")
        request.predicate = NSPredicate(format: "name = %@", name)
        return try persistentContainer.viewContext.fetch(request)
    }

    func insertMultiCameraInViewContext(printerID: NSManagedObjectID, name: String) throws -> NSManagedObjectID {
        let camera = insertMultiCamera(in: persistentContainer.viewContext, printerID: printerID, name: name)
        try persistentContainer.viewContext.save()
        return camera.objectID
    }

    func fetchMultiCameraState(id: NSManagedObjectID) throws -> (cameraURL: String, streamRatio: String) {
        let context = printerManager.newPrivateContext(writer: "test.fetchCamera")
        var result: (cameraURL: String, streamRatio: String)?
        var caughtError: Error?
        context.performAndWait {
            do {
                let camera = try context.existingObject(with: id) as! MultiCamera
                result = (camera.cameraURL, camera.streamRatio)
            } catch {
                caughtError = error
            }
        }
        if let caughtError { throw caughtError }
        return try XCTUnwrap(result)
    }

    func freshMultiCameraCount(named name: String) throws -> Int {
        let context = printerManager.newPrivateContext(writer: "test.fetchCameraCount")
        var count = 0
        context.performAndWait {
            let request = NSFetchRequest<MultiCamera>(entityName: "MultiCamera")
            request.predicate = NSPredicate(format: "name = %@", name)
            count = (try? context.count(for: request)) ?? 0
        }
        return count
    }

    func viewContextChangeExpectation(_ condition: @escaping () -> Bool) -> XCTestExpectation {
        expectation(forNotification: .NSManagedObjectContextObjectsDidChange, object: persistentContainer.viewContext) { _ in
            condition()
        }
    }
}
