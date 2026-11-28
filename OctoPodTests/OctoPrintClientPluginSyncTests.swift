import XCTest
import CoreData
@testable import OctoPod

final class OctoPrintClientPluginSyncTests: PrinterManagerTestCase {
    private final class AddResultPrinterManager: PrinterManager {
        private var saveResultsByWriter: [String: [Bool]] = [:]

        func configure(multiCameraSaveResults: [Bool] = [], enclosureSaveResults: [Bool] = [], blTouchSaveResults: [Bool] = []) {
            saveResultsByWriter["reconcileMultiCameras"] = multiCameraSaveResults
            saveResultsByWriter["reconcileEnclosure"] = enclosureSaveResults
            saveResultsByWriter["reconcileBLTouch"] = blTouchSaveResults
        }

        override func newPrivateContext(writer: String = #function) -> NSManagedObjectContext {
            if var results = saveResultsByWriter[writer], !results.isEmpty {
                let shouldSucceed = results.removeFirst()
                saveResultsByWriter[writer] = results
                if !shouldSucceed {
                    let failingContext = FailingSaveContext(concurrencyType: .privateQueueConcurrencyType)
                    failingContext.persistentStoreCoordinator = persistentContainer.persistentStoreCoordinator
                    failingContext.name = "PrinterManager.\(writer)"
                    failingContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
                    return failingContext
                }
            }
            return super.newPrivateContext(writer: writer)
        }
    }

    private final class SettingsDelegate: OctoPrintSettingsDelegate {
        var cameraURLs: [[String]] = []
        var enclosureInputsChangedCount = 0
        var enclosureOutputsChangedCount = 0
        var blTouchInstalledEvents: [Bool] = []

        func camerasChanged(camerasURLs: Array<String>) {
            cameraURLs.append(camerasURLs)
        }

        func enclosureInputsChanged() {
            enclosureInputsChangedCount += 1
        }

        func enclosureOutputsChanged() {
            enclosureOutputsChangedCount += 1
        }

        func blTouchSettingsChanged(installed: Bool) {
            blTouchInstalledEvents.append(installed)
        }
    }

    private var addResultPrinterManager: AddResultPrinterManager!
    private var client: OctoPrintClient!
    private var settingsDelegate: SettingsDelegate!

    override func setUpWithError() throws {
        try super.setUpWithError()
        addResultPrinterManager = AddResultPrinterManager(managedObjectContext: persistentContainer.viewContext, persistentContainer: persistentContainer)
        printerManager = addResultPrinterManager
        client = OctoPrintClient(printerManager: addResultPrinterManager, appConfiguration: AppConfiguration())
        settingsDelegate = SettingsDelegate()
        client.octoPrintSettingsDelegates.append(settingsDelegate)
    }

    override func tearDownWithError() throws {
        settingsDelegate = nil
        client = nil
        addResultPrinterManager = nil
        try super.tearDownWithError()
    }

    func testSuccessfulPluginAddsNotifyEachModelChangeOnce() throws {
        addResultPrinterManager.configure(multiCameraSaveResults: [true], enclosureSaveResults: [true], blTouchSaveResults: [true])
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "success")

        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: multiCamPlugins(profiles: [multiCamProfile(name: "camera-success", url: "http://camera/success")]))
        client.updatePrinterFromEnclosurePlugin(printerID: printerID, plugins: enclosurePlugins(inputs: [enclosureInput(index: 1, label: "input-success")], outputs: [enclosureOutput(index: 1, label: "output-success")]))
        client.updatePrinterFromBLTouchPlugin(printerID: printerID, plugins: blTouchPlugins())

        XCTAssertEqual(settingsDelegate.cameraURLs, [["http://camera/success"]])
        XCTAssertEqual(settingsDelegate.enclosureInputsChangedCount, 1)
        XCTAssertEqual(settingsDelegate.enclosureOutputsChangedCount, 1)
        XCTAssertEqual(settingsDelegate.blTouchInstalledEvents, [true])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "name"), ["camera-success"])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureInput", key: "label"), ["input-success"])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureOutput", key: "label"), ["output-success"])
        XCTAssertEqual(try freshEntityCount(entityName: "BLTouch"), 1)
    }

    func testFailedPluginAddsDoNotNotifyOrPersistModels() throws {
        addResultPrinterManager.configure(multiCameraSaveResults: [false], enclosureSaveResults: [false], blTouchSaveResults: [false])
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "failure")

        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: multiCamPlugins(profiles: [multiCamProfile(name: "camera-failed", url: "http://camera/failed")]))
        client.updatePrinterFromEnclosurePlugin(printerID: printerID, plugins: enclosurePlugins(inputs: [enclosureInput(index: 1, label: "input-failed")], outputs: [enclosureOutput(index: 1, label: "output-failed")]))
        client.updatePrinterFromBLTouchPlugin(printerID: printerID, plugins: blTouchPlugins())

        XCTAssertTrue(settingsDelegate.cameraURLs.isEmpty)
        XCTAssertEqual(settingsDelegate.enclosureInputsChangedCount, 0)
        XCTAssertEqual(settingsDelegate.enclosureOutputsChangedCount, 0)
        XCTAssertTrue(settingsDelegate.blTouchInstalledEvents.isEmpty)
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "name"), [])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureInput", key: "label"), [])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureOutput", key: "label"), [])
        XCTAssertEqual(try freshEntityCount(entityName: "BLTouch"), 0)
    }

    func testFailedPluginAddsDoNotPreventLaterIndependentAdds() throws {
        addResultPrinterManager.configure(multiCameraSaveResults: [false, true], enclosureSaveResults: [false, true], blTouchSaveResults: [false, true])
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "mixed")

        let profiles = [
            multiCamProfile(name: "camera-one", url: "http://camera/one"),
            multiCamProfile(name: "camera-two", url: "http://camera/two")
        ]
        let enclosure = enclosurePlugins(inputs: [
            enclosureInput(index: 1, label: "input-one"),
            enclosureInput(index: 2, label: "input-two")
        ], outputs: [
            enclosureOutput(index: 1, label: "output-one"),
            enclosureOutput(index: 2, label: "output-two")
        ])
        let blTouch = blTouchPlugins()

        // First syncs fail atomically with no partial commits or notifications.
        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: multiCamPlugins(profiles: profiles))
        client.updatePrinterFromEnclosurePlugin(printerID: printerID, plugins: enclosure)
        client.updatePrinterFromBLTouchPlugin(printerID: printerID, plugins: blTouch)
        XCTAssertTrue(settingsDelegate.cameraURLs.isEmpty)
        XCTAssertEqual(settingsDelegate.enclosureInputsChangedCount, 0)
        XCTAssertEqual(settingsDelegate.enclosureOutputsChangedCount, 0)
        XCTAssertTrue(settingsDelegate.blTouchInstalledEvents.isEmpty)
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "name"), [])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureInput", key: "label"), [])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureOutput", key: "label"), [])
        XCTAssertEqual(try freshEntityCount(entityName: "BLTouch"), 0)

        // Later syncs succeed cleanly.
        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: multiCamPlugins(profiles: profiles))
        client.updatePrinterFromEnclosurePlugin(printerID: printerID, plugins: enclosure)
        client.updatePrinterFromBLTouchPlugin(printerID: printerID, plugins: blTouch)

        XCTAssertEqual(settingsDelegate.cameraURLs, [["http://camera/one", "http://camera/two"]])
        XCTAssertEqual(settingsDelegate.enclosureInputsChangedCount, 1)
        XCTAssertEqual(settingsDelegate.enclosureOutputsChangedCount, 1)
        XCTAssertEqual(settingsDelegate.blTouchInstalledEvents, [true])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "name"), ["camera-one", "camera-two"])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureInput", key: "label"), ["input-one", "input-two"])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureOutput", key: "label"), ["output-one", "output-two"])
        XCTAssertEqual(try freshEntityCount(entityName: "BLTouch"), 1)
    }

    func testOverlappingMultiCamResponsesOnSQLiteStoreYieldFourCameras() throws {
        let (sqliteContainer, tempDir) = try makeSQLiteContainer()
        defer { teardownSQLiteContainer(sqliteContainer, tempDir: tempDir) }

        let sqliteManager = PrinterManager(managedObjectContext: sqliteContainer.viewContext, persistentContainer: sqliteContainer)
        let printerID = try insertSQLitePrinter(in: sqliteContainer, name: "MK3", hostname: "http://mk3.local")

        let appConfig = AppConfiguration()
        let clients = (0..<4).map { _ in OctoPrintClient(printerManager: sqliteManager, appConfiguration: appConfig) }
        defer {
            for c in clients {
                appConfig.remove(appConfigurationDelegate: c)
            }
        }
        let plugins = multiCamPlugins(profiles: [
            multiCamProfile(name: "Cam 1", url: "/webcam1/?action=stream"),
            multiCamProfile(name: "Cam 2", url: "/webcam2/?action=stream"),
            multiCamProfile(name: "Cam 3", url: "/webcam3/?action=stream"),
            multiCamProfile(name: "Cam 4", url: "/webcam4/?action=stream")
        ])

        runConcurrently(workers: 8) { index in
            clients[index % clients.count].updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: plugins)
        }

        let verifyContext = sqliteManager.newPrivateContext(writer: "test.sqlite.verify")
        var indices: [Int16] = []
        var names: [String] = []
        verifyContext.performAndWait {
            let request = NSFetchRequest<MultiCamera>(entityName: "MultiCamera")
            request.sortDescriptors = [NSSortDescriptor(key: "index_id", ascending: true)]
            let rows = (try? verifyContext.fetch(request)) ?? []
            indices = rows.map(\.index_id)
            names = rows.map(\.name)
        }
        XCTAssertEqual(indices, [1, 2, 3, 4])
        XCTAssertEqual(names, ["Cam 1", "Cam 2", "Cam 3", "Cam 4"])
    }

    func testOverlappingEnclosureResponsesOnSQLiteStoreYieldNoDuplicates() throws {
        let (sqliteContainer, tempDir) = try makeSQLiteContainer()
        defer { teardownSQLiteContainer(sqliteContainer, tempDir: tempDir) }

        let sqliteManager = PrinterManager(managedObjectContext: sqliteContainer.viewContext, persistentContainer: sqliteContainer)
        let printerID = try insertSQLitePrinter(in: sqliteContainer, name: "MK3", hostname: "http://mk3.local")

        let appConfig = AppConfiguration()
        let clients = (0..<4).map { _ in OctoPrintClient(printerManager: sqliteManager, appConfiguration: appConfig) }
        defer {
            for c in clients {
                appConfig.remove(appConfigurationDelegate: c)
            }
        }
        let plugins = enclosurePlugins(
            inputs: [
                enclosureInput(index: 1, label: "Chamber"),
                enclosureInput(index: 2, label: "Ambient")
            ],
            outputs: [
                enclosureOutput(index: 1, label: "Light"),
                enclosureOutput(index: 2, label: "Exhaust")
            ]
        )

        runConcurrently(workers: 8) { index in
            clients[index % clients.count].updatePrinterFromEnclosurePlugin(printerID: printerID, plugins: plugins)
        }

        let verifyContext = sqliteManager.newPrivateContext(writer: "test.sqlite.verifyEnclosure")
        var inputIDs: [Int16] = []
        var outputIDs: [Int16] = []
        verifyContext.performAndWait {
            let inReq = NSFetchRequest<EnclosureInput>(entityName: "EnclosureInput")
            inReq.sortDescriptors = [NSSortDescriptor(key: "index_id", ascending: true)]
            inputIDs = ((try? verifyContext.fetch(inReq)) ?? []).map(\.index_id)

            let outReq = NSFetchRequest<EnclosureOutput>(entityName: "EnclosureOutput")
            outReq.sortDescriptors = [NSSortDescriptor(key: "index_id", ascending: true)]
            outputIDs = ((try? verifyContext.fetch(outReq)) ?? []).map(\.index_id)
        }
        XCTAssertEqual(inputIDs, [1, 2])
        XCTAssertEqual(outputIDs, [1, 2])
    }

    func testEnclosureSyncHealsDuplicatesHandlesHiddenAndUninstallAndFailedSave() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "enclosure-heal.local")
        let seedContext = addResultPrinterManager.newPrivateContext(writer: "test.seedDuplicateEnclosure")
        seedContext.performAndWait {
            for _ in 0..<2 {
                XCTAssertTrue(seedEnclosureInput(in: seedContext, printerID: printerID, index: 1, type: "temperature", label: "Chamber", useFahrenheit: false))
                XCTAssertTrue(seedEnclosureOutput(in: seedContext, printerID: printerID, index: 1, type: "regular", label: "Light"))
                XCTAssertTrue(seedEnclosureOutput(in: seedContext, printerID: printerID, index: 2, type: "regular", label: "Hidden Fan"))
            }
        }
        XCTAssertEqual(try freshInt16s(entityName: "EnclosureInput", key: "index_id"), [1, 1])
        XCTAssertEqual(try freshInt16s(entityName: "EnclosureOutput", key: "index_id"), [1, 1, 2, 2])

        // Failed save leaves prior rows untouched and emits no notifications.
        addResultPrinterManager.configure(enclosureSaveResults: [false, true])
        let updatedPlugins = enclosurePlugins(
            inputs: [enclosureInput(index: 1, label: "Chamber F")],
            outputs: [
                enclosureOutput(index: 1, label: "LED Strip"),
                enclosureOutput(index: 2, label: "Hidden Fan", hidden: true)
            ]
        )
        client.updatePrinterFromEnclosurePlugin(printerID: printerID, plugins: updatedPlugins)
        XCTAssertEqual(settingsDelegate.enclosureInputsChangedCount, 0)
        XCTAssertEqual(settingsDelegate.enclosureOutputsChangedCount, 0)
        XCTAssertEqual(try freshInt16s(entityName: "EnclosureInput", key: "index_id"), [1, 1])
        XCTAssertEqual(try freshInt16s(entityName: "EnclosureOutput", key: "index_id"), [1, 1, 2, 2])

        // Next sync commits atomically: updates values, prunes duplicates, and drops hidden output.
        client.updatePrinterFromEnclosurePlugin(printerID: printerID, plugins: updatedPlugins)
        XCTAssertEqual(settingsDelegate.enclosureInputsChangedCount, 1)
        XCTAssertEqual(settingsDelegate.enclosureOutputsChangedCount, 1)
        XCTAssertEqual(try freshInt16s(entityName: "EnclosureInput", key: "index_id"), [1])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureInput", key: "label"), ["Chamber F"])
        XCTAssertEqual(try freshInt16s(entityName: "EnclosureOutput", key: "index_id"), [1])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureOutput", key: "label"), ["LED Strip"])

        // Omitting rpi_outputs leaves outputs intact while updating inputs.
        let inputsOnlyPlugin: NSDictionary = [Plugins.ENCLOSURE: ["rpi_inputs": [enclosureInput(index: 1, label: "Chamber C")]] as NSDictionary]
        client.updatePrinterFromEnclosurePlugin(printerID: printerID, plugins: inputsOnlyPlugin)
        XCTAssertEqual(settingsDelegate.enclosureInputsChangedCount, 2)
        XCTAssertEqual(settingsDelegate.enclosureOutputsChangedCount, 1)
        XCTAssertEqual(try freshStrings(entityName: "EnclosureInput", key: "label"), ["Chamber C"])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureOutput", key: "label"), ["LED Strip"])

        // Uninstalling Enclosure (absent from plugins) cleans up both inputs and outputs.
        client.updatePrinterFromEnclosurePlugin(printerID: printerID, plugins: [:])
        XCTAssertEqual(settingsDelegate.enclosureInputsChangedCount, 3)
        XCTAssertEqual(settingsDelegate.enclosureOutputsChangedCount, 2)
        XCTAssertEqual(try freshStrings(entityName: "EnclosureInput", key: "label"), [])
        XCTAssertEqual(try freshStrings(entityName: "EnclosureOutput", key: "label"), [])
    }

    func testOverlappingBLTouchResponsesYieldSingleRowAndUninstallDeletesCleanly() throws {
        let (sqliteContainer, tempDir) = try makeSQLiteContainer()
        defer { teardownSQLiteContainer(sqliteContainer, tempDir: tempDir) }

        let sqliteManager = PrinterManager(managedObjectContext: sqliteContainer.viewContext, persistentContainer: sqliteContainer)
        let printerID = try insertSQLitePrinter(in: sqliteContainer, name: "MK3", hostname: "http://mk3.local")

        let appConfig = AppConfiguration()
        let clients = (0..<4).map { _ in OctoPrintClient(printerManager: sqliteManager, appConfiguration: appConfig) }
        defer {
            for c in clients {
                appConfig.remove(appConfigurationDelegate: c)
            }
        }
        let delegate = SettingsDelegate()
        clients[0].octoPrintSettingsDelegates.append(delegate)
        let plugins = blTouchPlugins(probeUp: "M280 P0 S90")

        runConcurrently(workers: 8) { index in
            clients[index % clients.count].updatePrinterFromBLTouchPlugin(printerID: printerID, plugins: plugins)
        }

        let verifyContext = sqliteManager.newPrivateContext(writer: "test.sqlite.verifyBLTouch")
        var totalRows = 0
        var probeUp: String?
        verifyContext.performAndWait {
            let request = NSFetchRequest<BLTouch>(entityName: "BLTouch")
            let rows = (try? verifyContext.fetch(request)) ?? []
            totalRows = rows.count
            probeUp = rows.first?.cmdProbeUp
        }
        // Exactly one BLTouch row exists (no orphaned duplicates).
        XCTAssertEqual(totalRows, 1)
        XCTAssertEqual(probeUp, "M280 P0 S90")

        // Updating changes the existing row without creating another.
        clients[0].updatePrinterFromBLTouchPlugin(printerID: printerID, plugins: blTouchPlugins(probeUp: "M280 P0 S91"))
        verifyContext.performAndWait {
            verifyContext.refreshAllObjects()
            let request = NSFetchRequest<BLTouch>(entityName: "BLTouch")
            let rows = (try? verifyContext.fetch(request)) ?? []
            totalRows = rows.count
            probeUp = rows.first?.cmdProbeUp
        }
        XCTAssertEqual(totalRows, 1)
        XCTAssertEqual(probeUp, "M280 P0 S91")
        XCTAssertEqual(delegate.blTouchInstalledEvents.last, true)

        // Uninstalling BLTouch deletes the row cleanly (0 rows, no orphan) and notifies installed: false.
        clients[0].updatePrinterFromBLTouchPlugin(printerID: printerID, plugins: [:])
        verifyContext.performAndWait {
            verifyContext.refreshAllObjects()
            let request = NSFetchRequest<BLTouch>(entityName: "BLTouch")
            totalRows = (try? verifyContext.count(for: request)) ?? -1
        }
        XCTAssertEqual(totalRows, 0)
        XCTAssertEqual(delegate.blTouchInstalledEvents.last, false)
    }

    func testBLTouchSyncHealsHistoricalDuplicateRowsAndUninstallRemovesAll() throws {
        let (sqliteContainer, tempDir) = try makeSQLiteContainer()
        defer { teardownSQLiteContainer(sqliteContainer, tempDir: tempDir) }

        let sqliteManager = PrinterManager(managedObjectContext: sqliteContainer.viewContext, persistentContainer: sqliteContainer)
        let appConfig = AppConfiguration()
        let sqliteClient = OctoPrintClient(printerManager: sqliteManager, appConfiguration: appConfig)
        defer { appConfig.remove(appConfigurationDelegate: sqliteClient) }
        let delegate = SettingsDelegate()
        sqliteClient.octoPrintSettingsDelegates.append(delegate)

        // Seed two BLTouch rows linked to the same printer via sibling contexts (reproducing the historical race).
        func seedDuplicateBLTouch(for printerID: NSManagedObjectID) {
            let ctxA = sqliteManager.newPrivateContext(writer: "test.seedBLTouchA")
            let ctxB = sqliteManager.newPrivateContext(writer: "test.seedBLTouchB")
            var printerA: Printer!
            var printerB: Printer!
            ctxA.performAndWait {
                printerA = ctxA.object(with: printerID) as? Printer
                XCTAssertNil(printerA.blTouch)
            }
            ctxB.performAndWait {
                printerB = ctxB.object(with: printerID) as? Printer
                XCTAssertNil(printerB.blTouch)
            }
            ctxA.performAndWait {
                XCTAssertTrue(seedBLTouch(in: ctxA, printerID: printerID, using: sqliteManager))
            }
            ctxB.performAndWait {
                XCTAssertTrue(seedBLTouch(in: ctxB, printerID: printerID, using: sqliteManager))
            }
        }

        func linkedBLTouchRows(for printerID: NSManagedObjectID) -> [BLTouch] {
            let ctx = sqliteManager.newPrivateContext(writer: "test.fetchBLTouchRows")
            var rows: [BLTouch] = []
            ctx.performAndWait {
                let printer = ctx.object(with: printerID) as! Printer
                let request = NSFetchRequest<BLTouch>(entityName: "BLTouch")
                request.predicate = NSPredicate(format: "printer == %@", printer)
                rows = (try? ctx.fetch(request)) ?? []
            }
            return rows
        }

        // Case 1: Valid refresh prunes historical duplicate down to 1 row and applies update.
        let printer1ID = try insertSQLitePrinter(in: sqliteContainer, name: "MK3-Refresh", hostname: "http://mk3-1.local")
        seedDuplicateBLTouch(for: printer1ID)
        XCTAssertEqual(linkedBLTouchRows(for: printer1ID).count, 2)

        sqliteClient.updatePrinterFromBLTouchPlugin(printerID: printer1ID, plugins: blTouchPlugins(probeUp: "M280 P0 S95"))
        let verifyCtx = sqliteManager.newPrivateContext(writer: "test.verifyBLTouchHeal")
        var remainingCount = -1
        var updatedProbeUp: String?
        verifyCtx.performAndWait {
            let printer = verifyCtx.object(with: printer1ID) as! Printer
            let request = NSFetchRequest<BLTouch>(entityName: "BLTouch")
            request.predicate = NSPredicate(format: "printer == %@", printer)
            let rows = (try? verifyCtx.fetch(request)) ?? []
            remainingCount = rows.count
            updatedProbeUp = rows.first?.cmdProbeUp
        }
        XCTAssertEqual(remainingCount, 1)
        XCTAssertEqual(updatedProbeUp, "M280 P0 S95")
        XCTAssertEqual(delegate.blTouchInstalledEvents, [true])

        // Case 2: Confirmed removal removes ALL linked historical duplicate rows (0 remaining).
        let printer2ID = try insertSQLitePrinter(in: sqliteContainer, name: "MK3-Uninstall", hostname: "http://mk3-2.local")
        seedDuplicateBLTouch(for: printer2ID)
        XCTAssertEqual(linkedBLTouchRows(for: printer2ID).count, 2)

        sqliteClient.updatePrinterFromBLTouchPlugin(printerID: printer2ID, plugins: [:])
        XCTAssertEqual(linkedBLTouchRows(for: printer2ID).count, 0)
        XCTAssertEqual(delegate.blTouchInstalledEvents, [true, false])
    }

    func testMultiCamNullSlotPreservesPositionsOfLaterCameras() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "mk3-null-slot.local")
        let seedContext = addResultPrinterManager.newPrivateContext(writer: "test.seedNullSlotCameras")
        seedContext.performAndWait {
            XCTAssertTrue(seedMultiCamera(in: seedContext, printerID: printerID, index: 1, name: "Cam 1", cameraURL: "/cam1", cameraOrientation: Int16(UIImage.Orientation.up.rawValue), streamRatio: "16:9"))
            XCTAssertTrue(seedMultiCamera(in: seedContext, printerID: printerID, index: 2, name: "Cam 2", cameraURL: "/cam2", cameraOrientation: Int16(UIImage.Orientation.up.rawValue), streamRatio: "4:3"))
            XCTAssertTrue(seedMultiCamera(in: seedContext, printerID: printerID, index: 3, name: "Cam 3", cameraURL: "/cam3", cameraOrientation: Int16(UIImage.Orientation.up.rawValue), streamRatio: "16:9"))
        }

        // Slot 2 is NSNull() — camera 2 must be preserved at index 2 and camera 3 must stay at index 3.
        let profiles: NSArray = [
            multiCamProfile(name: "Cam 1 Updated", url: "/cam1"),
            NSNull(),
            multiCamProfile(name: "Cam 3 Updated", url: "/cam3")
        ]
        let plugins: NSDictionary = [Plugins.MULTICAM: ["multicam_profiles": profiles] as NSDictionary]
        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: plugins)

        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "index_id"), [1, 2, 3])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "name"), ["Cam 1 Updated", "Cam 2", "Cam 3 Updated"])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "cameraURL"), ["/cam1", "/cam2", "/cam3"])
        XCTAssertEqual(settingsDelegate.cameraURLs, [["/cam1", "/cam2", "/cam3"]])
    }

    func testMultiCamSyncHealsEightRowDuplicatesWhileApplyingFlip() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "mk3.local")
        let seedContext = addResultPrinterManager.newPrivateContext(writer: "test.seedDuplicateCameras")
        seedContext.performAndWait {
            for _ in 0..<2 {
                for index: Int16 in 1...4 {
                    XCTAssertTrue(seedMultiCamera(
                        in: seedContext,
                        printerID: printerID,
                        index: index,
                        name: "Cam \(index)",
                        cameraURL: "/webcam\(index)/?action=stream",
                        cameraOrientation: Int16(UIImage.Orientation.up.rawValue),
                        streamRatio: "16:9"
                    ))
                }
            }
        }
        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "index_id"), [1, 1, 2, 2, 3, 3, 4, 4])

        let profiles = [
            multiCamProfile(name: "Cam 1", url: " /webcam1/?action=stream ", flipH: true, flipV: true),
            multiCamProfile(name: "Cam 2", url: "/webcam2/?action=stream"),
            multiCamProfile(name: "Cam 3", url: "/webcam3/?action=stream"),
            multiCamProfile(name: "Cam 4", url: "/webcam4/?action=stream")
        ]
        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: multiCamPlugins(profiles: profiles))

        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "index_id"), [1, 2, 3, 4])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "name"), ["Cam 1", "Cam 2", "Cam 3", "Cam 4"])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "cameraURL"), [
            "/webcam1/?action=stream",
            "/webcam2/?action=stream",
            "/webcam3/?action=stream",
            "/webcam4/?action=stream"
        ])
        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "cameraOrientation"), [
            Int16(UIImage.Orientation.down.rawValue),
            Int16(UIImage.Orientation.up.rawValue),
            Int16(UIImage.Orientation.up.rawValue),
            Int16(UIImage.Orientation.up.rawValue)
        ])
        XCTAssertEqual(settingsDelegate.cameraURLs, [[
            "/webcam1/?action=stream",
            "/webcam2/?action=stream",
            "/webcam3/?action=stream",
            "/webcam4/?action=stream"
        ]])

        // A second identical sync should be a no-op with no extra notification.
        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: multiCamPlugins(profiles: profiles))
        XCTAssertEqual(settingsDelegate.cameraURLs.count, 1)
        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "index_id"), [1, 2, 3, 4])
    }

    func testMultiCamIncompleteProfilePreservesSavedCameraAndPrunesDuplicates() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "mk3-incomplete.local")
        let seedContext = addResultPrinterManager.newPrivateContext(writer: "test.seedIncompleteCameras")
        seedContext.performAndWait {
            XCTAssertTrue(seedMultiCamera(in: seedContext, printerID: printerID, index: 1, name: "Cam 1", cameraURL: "/cam1", cameraOrientation: Int16(UIImage.Orientation.up.rawValue), streamRatio: "16:9"))
            XCTAssertTrue(seedMultiCamera(in: seedContext, printerID: printerID, index: 2, name: "Cam 2 Saved", cameraURL: "/cam2-saved", cameraOrientation: Int16(UIImage.Orientation.down.rawValue), streamRatio: "4:3"))
            XCTAssertTrue(seedMultiCamera(in: seedContext, printerID: printerID, index: 2, name: "Cam 2 Duplicate", cameraURL: "/cam2-dup", cameraOrientation: Int16(UIImage.Orientation.up.rawValue), streamRatio: "4:3"))
            XCTAssertTrue(seedMultiCamera(in: seedContext, printerID: printerID, index: 3, name: "Cam 3", cameraURL: "/cam3", cameraOrientation: Int16(UIImage.Orientation.up.rawValue), streamRatio: "16:9"))
        }

        // Profile 2 omits streamRatio (incomplete); profile 4 also omits streamRatio with no saved row.
        let incompleteProfile2: NSDictionary = [
            "URL": "/cam2-new",
            "flipH": false,
            "flipV": false,
            "rotate90": false,
            "name": "Cam 2 New"
        ]
        let incompleteProfile4: NSDictionary = [
            "URL": "/cam4-incomplete",
            "flipH": false,
            "flipV": false,
            "rotate90": false,
            "name": "Cam 4 Incomplete"
        ]
        let plugins = multiCamPlugins(profiles: [
            multiCamProfile(name: "Cam 1 Updated", url: "/cam1"),
            incompleteProfile2,
            multiCamProfile(name: "Cam 3", url: "/cam3"),
            incompleteProfile4
        ])

        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: plugins)

        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "index_id"), [1, 2, 3])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "name"), ["Cam 1 Updated", "Cam 2 Saved", "Cam 3"])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "cameraURL"), ["/cam1", "/cam2-saved", "/cam3"])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "streamRatio"), ["16:9", "4:3", "16:9"])
        XCTAssertEqual(settingsDelegate.cameraURLs, [["/cam1", "/cam2-saved", "/cam3"]])

        // Re-syncing the same payload with an incomplete profile should keep the saved row untouched without notifying.
        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: plugins)
        XCTAssertEqual(settingsDelegate.cameraURLs.count, 1)
        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "index_id"), [1, 2, 3])
    }

    func testMultiCamFailedSaveLeavesPriorCamerasIntactWithoutNotification() throws {
        let printerID = try insertPrinter(defaultPrinter: true, hostname: "mk3-failed-save.local")
        let seedContext = addResultPrinterManager.newPrivateContext(writer: "test.seedPriorCameras")
        seedContext.performAndWait {
            XCTAssertTrue(seedMultiCamera(in: seedContext, printerID: printerID, index: 1, name: "Prior 1", cameraURL: "/prior1", cameraOrientation: Int16(UIImage.Orientation.up.rawValue), streamRatio: "16:9"))
            XCTAssertTrue(seedMultiCamera(in: seedContext, printerID: printerID, index: 2, name: "Prior 2", cameraURL: "/prior2", cameraOrientation: Int16(UIImage.Orientation.up.rawValue), streamRatio: "4:3"))
        }

        // Attempt a mixed update (index 1), delete (index 2), and insert (none) — then fail the single save.
        addResultPrinterManager.configure(multiCameraSaveResults: [false, true])
        let updatedProfiles = [
            multiCamProfile(name: "Updated 1", url: "/updated1", flipH: true, flipV: true)
        ]
        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: multiCamPlugins(profiles: updatedProfiles))

        XCTAssertTrue(settingsDelegate.cameraURLs.isEmpty)
        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "index_id"), [1, 2])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "name"), ["Prior 1", "Prior 2"])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "cameraURL"), ["/prior1", "/prior2"])
        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "cameraOrientation"), [
            Int16(UIImage.Orientation.up.rawValue),
            Int16(UIImage.Orientation.up.rawValue)
        ])

        // Once saves succeed again, the reconciliation commits atomically and notifies once.
        client.updatePrinterFromMultiCamPlugin(printerID: printerID, plugins: multiCamPlugins(profiles: updatedProfiles))
        XCTAssertEqual(settingsDelegate.cameraURLs, [["/updated1"]])
        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "index_id"), [1])
        XCTAssertEqual(try freshStrings(entityName: "MultiCamera", key: "name"), ["Updated 1"])
        XCTAssertEqual(try freshInt16s(entityName: "MultiCamera", key: "cameraOrientation"), [Int16(UIImage.Orientation.down.rawValue)])
    }

    private func multiCamPlugins(profiles: [NSDictionary]) -> NSDictionary {
        return [Plugins.MULTICAM: ["multicam_profiles": profiles] as NSDictionary] as NSDictionary
    }

    private func enclosurePlugins(inputs: [NSDictionary], outputs: [NSDictionary]) -> NSDictionary {
        return [Plugins.ENCLOSURE: ["rpi_inputs": inputs, "rpi_outputs": outputs] as NSDictionary] as NSDictionary
    }

    private func multiCamProfile(name: String, url: String, flipH: Bool = false, flipV: Bool = false, rotate90: Bool = false) -> NSDictionary {
        return ["URL": url, "flipH": flipH, "flipV": flipV, "rotate90": rotate90, "name": name, "streamRatio": "16:9"] as NSDictionary
    }

    private func enclosureInput(index: Int16, label: String) -> NSDictionary {
        return ["index_id": index, "input_type": "temperature", "label": label, "use_fahrenheit": false] as NSDictionary
    }

    private func enclosureOutput(index: Int16, label: String, hidden: Bool = false) -> NSDictionary {
        return ["index_id": index, "output_type": "regular", "label": label, "hide_btn_ui": hidden] as NSDictionary
    }

    private func blTouchPlugins(probeUp: String = "M280 P0 S90") -> NSDictionary {
        return [
            Plugins.BL_TOUCH: [
                "cmdProbeUp": probeUp,
                "cmdProbeDown": "M280 P0 S10",
                "cmdSelfTest": "M280 P0 S120",
                "cmdReleaseAlarm": "M280 P0 S160",
                "cmdProbeBed": "G29",
                "cmdSaveSettings": "M500"
            ] as NSDictionary
        ] as NSDictionary
    }

    private func makeSQLiteContainer() throws -> (NSPersistentContainer, URL) {
        let modelURL = try XCTUnwrap(Bundle(for: Printer.self).url(forResource: "OctoPod", withExtension: "momd"))
        let model = try XCTUnwrap(NSManagedObjectModel(contentsOf: modelURL))
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("OctoPodPluginSQLite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let sqliteContainer = NSPersistentContainer(name: "OctoPod", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: tempDir.appendingPathComponent("OctoPod.sqlite"))
        description.type = NSSQLiteStoreType
        sqliteContainer.persistentStoreDescriptions = [description]
        let loaded = expectation(description: "sqlite store loaded")
        sqliteContainer.loadPersistentStores { _, error in
            XCTAssertNil(error)
            loaded.fulfill()
        }
        wait(for: [loaded], timeout: 2)
        sqliteContainer.viewContext.automaticallyMergesChangesFromParent = true
        sqliteContainer.viewContext.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        return (sqliteContainer, tempDir)
    }

    private func teardownSQLiteContainer(_ container: NSPersistentContainer, tempDir: URL) {
        let coordinator = container.persistentStoreCoordinator
        for store in coordinator.persistentStores {
            try? coordinator.remove(store)
        }
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func insertSQLitePrinter(in container: NSPersistentContainer, name: String, hostname: String) throws -> NSManagedObjectID {
        let printer = NSEntityDescription.insertNewObject(forEntityName: "Printer", into: container.viewContext) as! Printer
        printer.name = name
        printer.hostname = hostname
        printer.defaultPrinter = true
        try container.viewContext.save()
        return printer.objectID
    }

    private func runConcurrently(workers: Int, _ body: @escaping (Int) -> Void) {
        let ready = DispatchSemaphore(value: 0)
        let start = DispatchSemaphore(value: 0)
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "test.concurrent.pluginSync", qos: .userInitiated, attributes: .concurrent)
        for index in 0..<workers {
            group.enter()
            queue.async {
                ready.signal()
                start.wait()
                body(index)
                group.leave()
            }
        }
        for _ in 0..<workers {
            XCTAssertEqual(ready.wait(timeout: .now() + 5), .success)
        }
        for _ in 0..<workers {
            start.signal()
        }
        XCTAssertEqual(group.wait(timeout: .now() + 10), .success)
    }

    private func freshEntityCount(entityName: String) throws -> Int {
        let context = printerManager.newPrivateContext(writer: "test.pluginSync.count")
        var count = 0
        var caughtError: Error?
        context.performAndWait {
            let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
            do {
                count = try context.count(for: request)
            } catch {
                caughtError = error
            }
        }
        if let caughtError { throw caughtError }
        return count
    }

    private func freshStrings(entityName: String, key: String) throws -> [String] {
        let context = printerManager.newPrivateContext(writer: "test.pluginSync.fetch")
        var values: [String] = []
        var caughtError: Error?
        context.performAndWait {
            let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
            request.sortDescriptors = [NSSortDescriptor(key: "index_id", ascending: true)]
            do {
                values = try context.fetch(request).compactMap { $0.value(forKey: key) as? String }
            } catch {
                caughtError = error
            }
        }
        if let caughtError { throw caughtError }
        return values
    }

    private func freshInt16s(entityName: String, key: String) throws -> [Int16] {
        let context = printerManager.newPrivateContext(writer: "test.pluginSync.fetchInt16")
        var values: [Int16] = []
        var caughtError: Error?
        context.performAndWait {
            let request = NSFetchRequest<NSManagedObject>(entityName: entityName)
            request.sortDescriptors = [NSSortDescriptor(key: "index_id", ascending: true)]
            do {
                values = try context.fetch(request).compactMap { $0.value(forKey: key) as? Int16 }
            } catch {
                caughtError = error
            }
        }
        if let caughtError { throw caughtError }
        return values
    }
}
