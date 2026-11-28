import Foundation
import UIKit
import CoreData

struct MultiCameraProfile: Equatable {
    let name: String
    let cameraURL: String
    let cameraOrientation: Int16
    let streamRatio: String
}

enum MultiCameraProfileSlot: Equatable {
    case complete(MultiCameraProfile)
    case incomplete
}

struct MultiCameraSyncResult: Equatable {
    let changed: Bool
    let cameraURLs: [String]
}

struct EnclosureInputProfile: Equatable {
    let index_id: Int16
    let type: String
    let label: String
    let useFahrenheit: Bool
}

struct EnclosureOutputProfile: Equatable {
    let index_id: Int16
    let type: String
    let label: String
}

struct EnclosureSyncResult: Equatable {
    let inputsChanged: Bool
    let outputsChanged: Bool
}

struct BLTouchSettings: Equatable {
    let cmdProbeUp: String
    let cmdProbeDown: String
    let cmdSelfTest: String
    let cmdReleaseAlarm: String
    let cmdProbeBed: String
    let cmdSaveSettings: String
}

struct BLTouchSyncResult: Equatable {
    let changed: Bool
    let installed: Bool
}

/// Manager of persistent printer information (OctoPrint servers) that are stored in the iPhone
/// Printer information (OctoPrint server info) is used for connecting to the server
class PrinterManager {
    let managedObjectContext: NSManagedObjectContext // Main Queue. Should only be used by Main thread
    let persistentContainer: NSPersistentContainer // Persistent Container for the entire app
    private let pluginSyncQueue = DispatchQueue(label: "org.OctoPod.PrinterManager.pluginSync")

    init(managedObjectContext: NSManagedObjectContext, persistentContainer: NSPersistentContainer) {
        self.managedObjectContext = managedObjectContext
        self.persistentContainer = persistentContainer
    }

    // MARK: Private context operations
    
    /// Context to use when not running in main thread and using Core Data.
    ///
    /// Each caller gets a sibling context, so a property-level merge policy is
    /// required to preserve values written by other writers to different
    /// Printer properties. If two writers change the same property, the
    /// context saving last wins for that property.
    ///
    /// Concurrency rule for plugin child entities:
    /// When a plugin reads existing child rows (`MultiCamera`, `EnclosureInput`,
    /// `EnclosureOutput`, `BLTouch`, or future child entities) to decide what to
    /// insert, update, or delete, do not orchestrate row-by-row writes on a bare
    /// `newPrivateContext()`. Put the read and staged writes inside
    /// `performPluginReconciliation(writer:printerID:noChangeResult:reconcile:)`:
    /// that helper owns serialization, the single save, and rollback, and callers
    /// notify delegates only after commit.
    ///
    /// Serialization protects the Core Data read-modify-write from concurrent
    /// duplicates and partial saves, while features that require the newest network
    /// request to win (preventing stale out-of-order responses from overwriting newer
    /// state) still need a separate freshness check (for example, `TimeToFilamentService`).
    func newPrivateContext(writer: String = #function) -> NSManagedObjectContext {
        // Create a new background managed object context
        let context = persistentContainer.newBackgroundContext()
        context.name = "PrinterManager.\(writer)"
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy

        return context
    }

    /// Context to use for Core Data depending on thread being used
    func safePrivateContext() -> NSManagedObjectContext {
        return Thread.current.isMainThread ? managedObjectContext : newPrivateContext()
    }

    // MARK: Reading operations

    func getDefaultPrinter() -> Printer? {
        if !Thread.current.isMainThread {
            NSLog("**** POTENTIAL APP CRASH: Using CoreData from non-main thread using objectContext for main")
        }
        return getDefaultPrinter(context: managedObjectContext)
    }

    func getDefaultPrinter(context: NSManagedObjectContext) -> Printer? {
        let fetchRequest: NSFetchRequest<NSFetchRequestResult> = Printer.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "defaultPrinter = YES")
        
        var result: Printer?
        context.performAndWait {
            if let fetchResults = (try? context.fetch(fetchRequest)) as? [Printer] {
                if fetchResults.count > 0 {
                    result = fetchResults[0]
                }
            }
        }
        return result
    }

    /// Fetch default printer using provided core data context and execute provided completion block in the same thread that fetched default printer
    func getDefaultPrinter(context: NSManagedObjectContext, completion: (Printer?) -> Void)  {
        let fetchRequest: NSFetchRequest<NSFetchRequestResult> = Printer.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "defaultPrinter = YES")
        
        context.performAndWait {
            if let fetchResults = (try? context.fetch(fetchRequest)) as? [Printer] {
                if fetchResults.count > 0 {
                    completion(fetchResults[0])
                } else {
                    completion(nil)
                }
            } else {
                completion(nil)
            }
        }
    }

    /// Get a printer by its record name. A record name is the PK
    /// used by CloudKit for each record
    func getPrinterByRecordName(recordName: String) -> Printer? {
        return getPrinterByName(context: managedObjectContext, name: recordName)
    }

    /// Get a printer by its record name. A record name is the PK
    /// used by CloudKit for each record
    func getPrinterByRecordName(context: NSManagedObjectContext, recordName: String) -> Printer? {
        let fetchRequest: NSFetchRequest<NSFetchRequestResult> = Printer.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "recordName = %@", recordName)
        
        var result: Printer?
        context.performAndWait {
            if let fetchResults = (try? context.fetch(fetchRequest)) as? [Printer] {
                if fetchResults.count > 0 {
                    result = fetchResults[0]
                }
            }
        }
        return result
    }

    func getPrinterByName(name: String) -> Printer? {
        return getPrinterByName(context: managedObjectContext, name: name)
    }

    func getPrinterByName(context: NSManagedObjectContext, name: String) -> Printer? {
        let fetchRequest: NSFetchRequest<NSFetchRequestResult> = Printer.fetchRequest()
        fetchRequest.predicate = NSPredicate(format: "name = %@", name)
        
        var result: Printer?
        context.performAndWait {
            if let fetchResults = (try? context.fetch(fetchRequest)) as? [Printer] {
                if fetchResults.count > 0 {
                    result = fetchResults[0]
                }
            }
        }

        return result
    }

    func getPrinterByObjectURL(url: URL) -> Printer? {
        return getPrinterByObjectURL(context: managedObjectContext, url: url)
    }
    
    func getPrinterByObjectURL(context: NSManagedObjectContext, url: URL) -> Printer? {
        if let objectID = context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url) {
            var result: Printer?
            context.performAndWait {
                if let printer = context.object(with: objectID) as? Printer {
                    result = printer
                }
            }
            return result
        }
        return nil
    }
    
    /// Fetch requested printer using provided core data context and execute provided completion block in the same thread that fetched requested printer
    func getPrinterByObjectURL(context: NSManagedObjectContext, url: URL, completion: (Printer?) -> Void)  {
        if let objectID = context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: url) {
            context.performAndWait {
                if let printer = context.object(with: objectID) as? Printer {
                    completion(printer)
                } else {
                    completion(nil)
                }
            }
        } else {
            completion(nil)
        }
    }

    /// Return whether the printer identified by the object URL has PrintTimeGenius installed.
    /// The managed object remains confined to the provided context's queue.
    func isPrintTimeGeniusInstalled(context: NSManagedObjectContext, objectURL: URL) -> Bool {
        var installed = false
        context.performAndWait {
            if let objectID = context.persistentStoreCoordinator?.managedObjectID(forURIRepresentation: objectURL),
               let printer = context.object(with: objectID) as? Printer {
                installed = printer.printTimeGeniusInstalled
            }
        }
        return installed
    }
    
    func getPrinters(context: NSManagedObjectContext) -> [Printer] {
        context.performAndWait {
            (try? fetchPrinters(in: context)) ?? []
        }
    }

    /// Call on the context's queue when a failed fetch must be distinguished from an empty store.
    func fetchPrinters(in context: NSManagedObjectContext) throws -> [Printer] {
        let request = NSFetchRequest<Printer>(entityName: "Printer")
        request.sortDescriptors = [NSSortDescriptor(key: "position", ascending: true), NSSortDescriptor(key: "name", ascending: true)]
        return try context.fetch(request)
    }
    
    /// Fetch all printers using provided core data context and execute provided completion block in the same thread that fetched the printers
    func getPrinters(context: NSManagedObjectContext, completion: ([Printer]) -> Void) {
        let fetchRequest: NSFetchRequest<NSFetchRequestResult> = Printer.fetchRequest()
        fetchRequest.sortDescriptors = [NSSortDescriptor(key: "position", ascending: true), NSSortDescriptor(key: "name", ascending: true)]
        
        context.performAndWait {
            if let fetchResults = (try? context.fetch(fetchRequest)) as? [Printer] {
                completion(fetchResults)
            } else {
                completion([])
            }
       }
    }
    
    func getPrinters() -> [Printer] {
        return getPrinters(context: managedObjectContext)
    }
    
    // MARK: Writing operations
    
    func addPrinter(connectionType: PrinterConnectionType, name: String, hostname: String, apiKey: String, username: String?, password: String?, headers: String?, position: Int16, iCloudUpdate: Bool, modified: Date = Date()) -> Bool {
        let context = newPrivateContext()
        return context.performAndWait {
            let printer = insertPrinter(in: context, isDefault: getDefaultPrinter(context: context) == nil)
            printer.setPrinterConnectionType(connectionType: connectionType)
            printer.name = name
            printer.hostname = hostname
            printer.apiKey = apiKey
            printer.userModified = modified // Track when settings were modified
            printer.position = position
            
            printer.username = username
            printer.password = password
            
            printer.headers = headers
            
            // Mark if printer needs to be updated in iCloud
            printer.iCloudUpdate = iCloudUpdate
            
            return saveObject(printer, context: context)
        }
    }

    /// Prepare a printer on the context's queue so callers can save its identity with its fields.
    func insertPrinter(in context: NSManagedObjectContext, isDefault: Bool) -> Printer {
        let printer = NSEntityDescription.insertNewObject(forEntityName: "Printer", into: context) as! Printer
        printer.defaultPrinter = isDefault
        printer.sdSupport = true
        printer.cameraOrientation = Int16(UIImage.Orientation.up.rawValue)
        printer.invertX = false
        printer.invertY = false
        printer.invertZ = false
        return printer
    }

    /// Shared transaction boundary for serialized, atomic plugin relationship reconciliations.
    ///
    /// Runs on `pluginSyncQueue` with a fresh private context, saves once if mutated, rolls back
    /// with `noChangeResult` on save failure, and evaluates `committedResult` only after commit.
    private func performPluginReconciliation<Result>(
        writer: String,
        printerID: NSManagedObjectID,
        noChangeResult: Result,
        reconcile: (NSManagedObjectContext, Printer) -> (mutated: Bool, committedResult: () -> Result)
    ) -> Result {
        return pluginSyncQueue.sync {
            let context = newPrivateContext(writer: writer)
            var result = noChangeResult
            context.performAndWait {
                guard let printerToUpdate = try? context.existingObject(with: printerID) as? Printer,
                      !printerToUpdate.isDeleted else {
                    return
                }
                let plan = reconcile(context, printerToUpdate)
                guard plan.mutated else {
                    return
                }
                do {
                    try context.save()
                    result = plan.committedResult()
                } catch let error as NSError {
                    context.rollback()
                    self.logSaveObjectError(error, context: context, objectID: printerID)
                    result = noChangeResult
                }
            }
            return result
        }
    }

    /// Atomically reconciles a printer's stored `MultiCamera` records against the
    /// ordered profile slots reported by OctoPrint's MultiCam plugin.
    ///
    /// Serialized on `pluginSyncQueue` so concurrent `/api/settings` refreshes
    /// across sibling contexts or multiple `OctoPrintClient` instances cannot insert
    /// duplicate rows. All inserts, updates, and removals commit in a single save on
    /// a fresh background context; on save failure, no partial changes are persisted
    /// and `changed` is `false`.
    func reconcileMultiCameras(printerID: NSManagedObjectID, profiles: [MultiCameraProfileSlot]) -> MultiCameraSyncResult {
        return performPluginReconciliation(
            writer: "reconcileMultiCameras",
            printerID: printerID,
            noChangeResult: MultiCameraSyncResult(changed: false, cameraURLs: [])
        ) { context, printerToUpdate in
            let existingCameras = Array(printerToUpdate.multiCameras ?? []).sorted {
                if $0.index_id != $1.index_id {
                    return $0.index_id < $1.index_id
                }
                return $0.objectID.uriRepresentation().absoluteString < $1.objectID.uriRepresentation().absoluteString
            }
            var keptCameraIDs: Set<NSManagedObjectID> = []
            var reconciledCameras: [(index: Int16, camera: MultiCamera)] = []
            var mutated = false

            for (offset, slot) in profiles.enumerated() {
                let index = Int16(offset + 1)
                let matchingCameras = existingCameras.filter {
                    $0.index_id == index && !keptCameraIDs.contains($0.objectID)
                }
                switch slot {
                case .complete(let profile):
                    if let existingCamera = matchingCameras.first(where: {
                        $0.name == profile.name &&
                        $0.cameraURL == profile.cameraURL &&
                        $0.cameraOrientation == profile.cameraOrientation &&
                        $0.streamRatio == profile.streamRatio
                    }) ?? matchingCameras.first {
                        keptCameraIDs.insert(existingCamera.objectID)
                        if existingCamera.name != profile.name ||
                           existingCamera.cameraURL != profile.cameraURL ||
                           existingCamera.cameraOrientation != profile.cameraOrientation ||
                           existingCamera.streamRatio != profile.streamRatio {
                            existingCamera.name = profile.name
                            existingCamera.cameraURL = profile.cameraURL
                            existingCamera.cameraOrientation = profile.cameraOrientation
                            existingCamera.streamRatio = profile.streamRatio
                            mutated = true
                        }
                        reconciledCameras.append((index: index, camera: existingCamera))
                    } else {
                        let newCamera = NSEntityDescription.insertNewObject(forEntityName: "MultiCamera", into: context) as! MultiCamera
                        newCamera.index_id = index
                        newCamera.name = profile.name
                        newCamera.cameraURL = profile.cameraURL
                        newCamera.cameraOrientation = profile.cameraOrientation
                        newCamera.streamRatio = profile.streamRatio
                        newCamera.printer = printerToUpdate
                        mutated = true
                        reconciledCameras.append((index: index, camera: newCamera))
                    }
                case .incomplete:
                    // Preserve one existing row for a present-but-incomplete profile so
                    // missing fields (e.g., streamRatio) or unreadable entries do not drop a saved camera.
                    if let existingCamera = matchingCameras.first {
                        keptCameraIDs.insert(existingCamera.objectID)
                        reconciledCameras.append((index: index, camera: existingCamera))
                    }
                }
            }

            // Remove cameras that no longer exist on the server as well as any duplicates for the same index.
            for existingCamera in existingCameras where !keptCameraIDs.contains(existingCamera.objectID) {
                context.delete(existingCamera)
                mutated = true
            }

            return (mutated: mutated, committedResult: {
                let committedURLs = reconciledCameras
                    .sorted { $0.index < $1.index }
                    .map { $0.camera.cameraURL }
                return MultiCameraSyncResult(changed: true, cameraURLs: committedURLs)
            })
        }
    }

    /// Atomically reconciles a printer's stored `EnclosureInput` and `EnclosureOutput`
    /// records against the parsed settings from OctoPrint's Enclosure plugin.
    ///
    /// Passing `nil` for `inputs` or `outputs` leaves that collection untouched; passing
    /// an array reconciles the stored rows to one row per `index_id`, pruning removed or
    /// duplicate rows. All mutations commit in a single save on a fresh background context.
    func reconcileEnclosure(printerID: NSManagedObjectID, inputs: [EnclosureInputProfile]?, outputs: [EnclosureOutputProfile]?) -> EnclosureSyncResult {
        return performPluginReconciliation(
            writer: "reconcileEnclosure",
            printerID: printerID,
            noChangeResult: EnclosureSyncResult(inputsChanged: false, outputsChanged: false)
        ) { context, printerToUpdate in
            var inputsMutated = false
            var outputsMutated = false

            if let inputs = inputs {
                let existingInputs = Array(printerToUpdate.enclosureInputs ?? []).sorted {
                    if $0.index_id != $1.index_id {
                        return $0.index_id < $1.index_id
                    }
                    return $0.objectID.uriRepresentation().absoluteString < $1.objectID.uriRepresentation().absoluteString
                }
                var keptInputIDs: Set<NSManagedObjectID> = []
                var seenIndices: Set<Int16> = []

                for profile in inputs {
                    guard seenIndices.insert(profile.index_id).inserted else {
                        continue
                    }
                    let matchingInputs = existingInputs.filter {
                        $0.index_id == profile.index_id && !keptInputIDs.contains($0.objectID)
                    }
                    if let existingInput = matchingInputs.first(where: {
                        $0.type == profile.type &&
                        $0.label == profile.label &&
                        $0.use_fahrenheit == profile.useFahrenheit
                    }) ?? matchingInputs.first {
                        keptInputIDs.insert(existingInput.objectID)
                        if existingInput.type != profile.type ||
                           existingInput.label != profile.label ||
                           existingInput.use_fahrenheit != profile.useFahrenheit {
                            existingInput.type = profile.type
                            existingInput.label = profile.label
                            existingInput.use_fahrenheit = profile.useFahrenheit
                            inputsMutated = true
                        }
                    } else {
                        let newInput = NSEntityDescription.insertNewObject(forEntityName: "EnclosureInput", into: context) as! EnclosureInput
                        newInput.index_id = profile.index_id
                        newInput.type = profile.type
                        newInput.label = profile.label
                        newInput.use_fahrenheit = profile.useFahrenheit
                        newInput.printer = printerToUpdate
                        inputsMutated = true
                    }
                }

                for existingInput in existingInputs where !keptInputIDs.contains(existingInput.objectID) {
                    context.delete(existingInput)
                    inputsMutated = true
                }
            }

            if let outputs = outputs {
                let existingOutputs = Array(printerToUpdate.enclosureOutputs ?? []).sorted {
                    if $0.index_id != $1.index_id {
                        return $0.index_id < $1.index_id
                    }
                    return $0.objectID.uriRepresentation().absoluteString < $1.objectID.uriRepresentation().absoluteString
                }
                var keptOutputIDs: Set<NSManagedObjectID> = []
                var seenIndices: Set<Int16> = []

                for profile in outputs {
                    guard seenIndices.insert(profile.index_id).inserted else {
                        continue
                    }
                    let matchingOutputs = existingOutputs.filter {
                        $0.index_id == profile.index_id && !keptOutputIDs.contains($0.objectID)
                    }
                    if let existingOutput = matchingOutputs.first(where: {
                        $0.type == profile.type &&
                        $0.label == profile.label
                    }) ?? matchingOutputs.first {
                        keptOutputIDs.insert(existingOutput.objectID)
                        if existingOutput.type != profile.type ||
                           existingOutput.label != profile.label {
                            existingOutput.type = profile.type
                            existingOutput.label = profile.label
                            outputsMutated = true
                        }
                    } else {
                        let newOutput = NSEntityDescription.insertNewObject(forEntityName: "EnclosureOutput", into: context) as! EnclosureOutput
                        newOutput.index_id = profile.index_id
                        newOutput.type = profile.type
                        newOutput.label = profile.label
                        newOutput.printer = printerToUpdate
                        outputsMutated = true
                    }
                }

                for existingOutput in existingOutputs where !keptOutputIDs.contains(existingOutput.objectID) {
                    context.delete(existingOutput)
                    outputsMutated = true
                }
            }

            return (mutated: inputsMutated || outputsMutated, committedResult: {
                EnclosureSyncResult(inputsChanged: inputsMutated, outputsChanged: outputsMutated)
            })
        }
    }

    /// Atomically reconciles all `BLTouch` rows linked to a printer against OctoPrint's BLTouch plugin.
    ///
    /// Fetches every `BLTouch` row referencing `printerToUpdate` so historical duplicate rows
    /// created by prior sibling-context races are pruned on refresh and removed completely on uninstall.
    func reconcileBLTouch(printerID: NSManagedObjectID, settings: BLTouchSettings?) -> BLTouchSyncResult {
        return performPluginReconciliation(
            writer: "reconcileBLTouch",
            printerID: printerID,
            noChangeResult: BLTouchSyncResult(changed: false, installed: settings != nil)
        ) { context, printerToUpdate in
            let request = NSFetchRequest<BLTouch>(entityName: "BLTouch")
            request.predicate = NSPredicate(format: "printer == %@", printerToUpdate)
            var linkedByID: [NSManagedObjectID: BLTouch] = [:]
            if let fetched = try? context.fetch(request) {
                for row in fetched {
                    linkedByID[row.objectID] = row
                }
            }
            if let current = printerToUpdate.blTouch {
                linkedByID[current.objectID] = current
            }
            let existingRows = linkedByID.values.sorted {
                $0.objectID.uriRepresentation().absoluteString < $1.objectID.uriRepresentation().absoluteString
            }

            var mutated = false
            if let settings = settings {
                let matchesSettings: (BLTouch) -> Bool = { row in
                    row.cmdProbeUp == settings.cmdProbeUp &&
                    row.cmdProbeDown == settings.cmdProbeDown &&
                    row.cmdSelfTest == settings.cmdSelfTest &&
                    row.cmdReleaseAlarm == settings.cmdReleaseAlarm &&
                    row.cmdProbeBed == settings.cmdProbeBed &&
                    row.cmdSaveSettings == settings.cmdSaveSettings
                }
                let kept: BLTouch?
                if let current = printerToUpdate.blTouch, matchesSettings(current) {
                    kept = current
                } else if let matching = existingRows.first(where: matchesSettings) {
                    kept = matching
                } else {
                    kept = printerToUpdate.blTouch ?? existingRows.first
                }

                if let kept = kept {
                    if printerToUpdate.blTouch !== kept {
                        printerToUpdate.blTouch = kept
                        mutated = true
                    }
                    if kept.printer !== printerToUpdate {
                        kept.printer = printerToUpdate
                        mutated = true
                    }
                    if !matchesSettings(kept) {
                        kept.cmdProbeUp = settings.cmdProbeUp
                        kept.cmdProbeDown = settings.cmdProbeDown
                        kept.cmdSelfTest = settings.cmdSelfTest
                        kept.cmdReleaseAlarm = settings.cmdReleaseAlarm
                        kept.cmdProbeBed = settings.cmdProbeBed
                        kept.cmdSaveSettings = settings.cmdSaveSettings
                        mutated = true
                    }
                    for extra in existingRows where extra.objectID != kept.objectID {
                        context.delete(extra)
                        mutated = true
                    }
                } else {
                    let blTouch = NSEntityDescription.insertNewObject(forEntityName: "BLTouch", into: context) as! BLTouch
                    blTouch.cmdProbeUp = settings.cmdProbeUp
                    blTouch.cmdProbeDown = settings.cmdProbeDown
                    blTouch.cmdSelfTest = settings.cmdSelfTest
                    blTouch.cmdReleaseAlarm = settings.cmdReleaseAlarm
                    blTouch.cmdProbeBed = settings.cmdProbeBed
                    blTouch.cmdSaveSettings = settings.cmdSaveSettings
                    blTouch.printer = printerToUpdate
                    mutated = true
                }
            } else if !existingRows.isEmpty {
                printerToUpdate.blTouch = nil
                for row in existingRows {
                    context.delete(row)
                }
                mutated = true
            }

            return (mutated: mutated, committedResult: {
                BLTouchSyncResult(changed: true, installed: settings != nil)
            })
        }
    }
    
    /// Make sure to call this only from main thread
    func changeToDefaultPrinter(_ printer: Printer) {
        changeToDefaultPrinter(printer, context: managedObjectContext)
    }
    
    fileprivate func changeToDefaultPrinter(_ printer: Printer, context: NSManagedObjectContext) {
        context.performAndWait {
            // Check if there is already a default Printer
            if let currentDefaultPrinter: Printer = self.getDefaultPrinter(context: context) {
                // Current default printer is no longer the default one
                currentDefaultPrinter.defaultPrinter = false
                self.updatePrinter(currentDefaultPrinter, context: context)
            }

            // Make this printer the default one
            let newDefaultPrinter = context.object(with: printer.objectID) as! Printer
            newDefaultPrinter.defaultPrinter = true
            updatePrinter(newDefaultPrinter, context: context)
        }
    }
    
    @discardableResult
    func updatePrinter(_ printer: Printer) -> Bool {
        return updatePrinter(printer, context: managedObjectContext)
    }
    
    @discardableResult
    func updatePrinter(_ printer: Printer, context: NSManagedObjectContext) -> Bool {
        switch context.concurrencyType {
        case .mainQueueConcurrencyType:
            // If context runs in main thread then just run this code
            do {
                try context.save()
                return true
            } catch let error as NSError {
                logPrinterSaveError(error, context: context, objectID: printer.objectID)
                return false
            }
        case .privateQueueConcurrencyType, .confinementConcurrencyType:
            // If context runs in a non-main thread then just run this code
            // .confinementConcurrencyType is not used. Delete once removed from Swift
            var saved = false
            context.performAndWait {
                do {
                    try context.save()
                    saved = true
                } catch let error as NSError {
                    self.logPrinterSaveError(error, context: context, objectID: printer.objectID)
                }
            }
            // The view context automatically merges saves from sibling contexts.
            // Do not save or refresh it here: it may have independent UI edits.
            return saved
        @unknown default:
            logUnknownContextConcurrencyType(operation: "updating printer", context: context)
            return false
        }
    }

    private func logUnknownContextConcurrencyType(operation: String, context: NSManagedObjectContext) {
        NSLog("Skipping %@ because the managed object context has an unknown concurrency type. writer=%@", operation, context.name ?? "(unnamed)")
    }

    private func logPrinterSaveError(_ error: NSError, context: NSManagedObjectContext, objectID: NSManagedObjectID) {
        NSLog("%@", Self.printerSaveDiagnostic(error, context: context, objectID: objectID))
    }

    static func printerSaveDiagnostic(_ error: NSError, context: NSManagedObjectContext, objectID: NSManagedObjectID) -> String {
        let details = sanitizedConflictDetails(error)
        return "Error updating printer. writer=\(context.name ?? "(unnamed)") objectID=\(objectID.uriRepresentation().absoluteString) domain=\(error.domain) code=\(error.code) description=\(error.localizedDescription)\(details)"
    }

    private static func sanitizedConflictDetails(_ error: NSError) -> String {
        var conflictDetails: [String] = []
        if let conflicts = error.userInfo[NSPersistentStoreSaveConflictsErrorKey] as? [NSMergeConflict] {
            conflictDetails = conflicts.map { conflict in
                let object = conflict.objectSnapshot ?? [:]
                let cached = conflict.cachedSnapshot ?? [:]
                let persisted = conflict.persistedSnapshot ?? [:]
                let keys = Self.conflictingPrinterPropertyKeys(objectSnapshot: object, cachedSnapshot: cached, persistedSnapshot: persisted)
                return "keys=\(keys)"
            }
        }
        return conflictDetails.isEmpty ? "" : ". Conflicts: \(conflictDetails.joined(separator: "; "))"
    }

    static func conflictingPrinterPropertyKeys(objectSnapshot: [String: Any], cachedSnapshot: [String: Any], persistedSnapshot: [String: Any]) -> [String] {
        let changedInContext = changedPrinterPropertyKeys(current: objectSnapshot, baseline: cachedSnapshot)
        let changedInStore = changedPrinterPropertyKeys(current: persistedSnapshot, baseline: cachedSnapshot)
        return changedInContext.intersection(changedInStore).sorted()
    }

    private static func changedPrinterPropertyKeys(current: [String: Any], baseline: [String: Any]) -> Set<String> {
        return Set(current.keys).union(baseline.keys).filter {
            !coreDataValuesEqual(current[$0], baseline[$0])
        }
    }

    private static func coreDataValuesEqual(_ lhs: Any?, _ rhs: Any?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (lhs?, rhs?):
            return (lhs as? NSObject)?.isEqual(rhs) ?? false
        default:
            return false
        }
    }
    
    // MARK: Generic db operations

    @discardableResult
    func saveObject(_ object: NSManagedObject, context: NSManagedObjectContext) -> Bool {
        switch context.concurrencyType {
        case .mainQueueConcurrencyType:
            do {
                try context.save()
                return true
            } catch let error as NSError {
                logSaveObjectError(error, context: context, objectID: object.objectID)
                return false
            }
        case .privateQueueConcurrencyType, .confinementConcurrencyType:
            var saved = false
            context.performAndWait {
                do {
                    try context.save()
                    saved = true
                } catch let error as NSError {
                    self.logSaveObjectError(error, context: context, objectID: object.objectID)
                }
            }
            return saved
        @unknown default:
            logUnknownContextConcurrencyType(operation: "saving object", context: context)
            return false
        }
    }

    private func logSaveObjectError(_ error: NSError, context: NSManagedObjectContext, objectID: NSManagedObjectID) {
        let details = Self.sanitizedConflictDetails(error)
        NSLog("Error saving object. writer=\(context.name ?? "(unnamed)") objectID=\(objectID.uriRepresentation().absoluteString) domain=\(error.domain) code=\(error.code) description=\(error.localizedDescription)\(details)")
    }
    
    @discardableResult
    func deleteObject(_ object: NSManagedObject, context: NSManagedObjectContext) -> Bool {
        switch context.concurrencyType {
        case .mainQueueConcurrencyType:
            var saved = false
            context.performAndWait {
                let objectID = object.objectID
                context.delete(object)
                do {
                    try context.save()
                    saved = true
                } catch let error as NSError {
                    self.logSaveObjectError(error, context: context, objectID: objectID)
                }
            }
            return saved
        case .privateQueueConcurrencyType, .confinementConcurrencyType:
            var saved = false
            context.performAndWait {
                let objectID = object.objectID
                context.delete(object)
                do {
                    try context.save()
                    saved = true
                } catch let error as NSError {
                    self.logSaveObjectError(error, context: context, objectID: objectID)
                }
            }
            return saved
        @unknown default:
            logUnknownContextConcurrencyType(operation: "deleting object", context: context)
            return false
        }
    }
    
    // MARK: Delete operations

    @discardableResult
    func deletePrinter(_ printer: Printer, context: NSManagedObjectContext) -> Bool {
        context.performAndWait {
            if printer.defaultPrinter {
                do {
                    let remaining = try fetchPrinters(in: context).filter { $0 != printer }
                    let replacement = remaining.first
                    for candidate in remaining where candidate.defaultPrinter != (candidate == replacement) {
                        candidate.defaultPrinter = candidate == replacement
                    }
                } catch {
                    NSLog("Error choosing a default printer before deletion: %@", String(describing: error))
                    return false
                }
            }
            context.delete(printer)
            return updatePrinter(printer, context: context)
        }
    }
    
    func deleteAllPrinters(context: NSManagedObjectContext) throws -> Bool {
        try context.performAndWait {
            let printers = try fetchPrinters(in: context)
            guard !printers.isEmpty else { return false }
            for printer in printers {
                context.delete(printer)
            }
            try context.save()
            return true
        }
    }

    // MARK: CloudKit related operations

    func resetPrintersForiCloud(context: NSManagedObjectContext) throws {
        try context.performAndWait {
            for printer in try fetchPrinters(in: context) {
                printer.recordName = nil
                printer.recordData = nil
                printer.iCloudUpdate = true
            }
            if context.hasChanges { try context.save() }
        }
    }

}
