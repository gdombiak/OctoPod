import WatchKit

class ExtensionDelegate: NSObject, WKApplicationDelegate {

    func applicationDidFinishLaunching() {
        // Initiate Watch Connectivity Session so we can talk to the iOS app
        WatchSessionManager.instance.startSession()
                
        // Perform any final initialization of your application.
    }

    func applicationDidBecomeActive() {
        // Restart any tasks that were paused (or not yet started) while the application was inactive. If the application was previously in the background, optionally refresh the user interface.
    }

    func applicationWillResignActive() {
        // Sent when the application is about to move from active to inactive state. This can occur for certain types of temporary interruptions (such as an incoming phone call or SMS message) or when the user quits the application and it begins the transition to the background state.
        // Use this method to pause ongoing tasks, disable timers, etc.
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        // Sent when the system needs to launch the application in the background to process tasks. Tasks arrive in a set, so loop through and process each one.
        for task in backgroundTasks {
            // Use a switch statement to check the task type
            switch task {
            case let backgroundTask as WKApplicationRefreshBackgroundTask:
                NSLog("Background task running. Refreshing current job info")
                var cancelScheduleWait: (() -> Void)?
                let refreshCycleID = WatchBackgroundRefreshScheduler.shared.beginBackgroundRefresh(userInfo: backgroundTask.userInfo)
                // Make sure we have an OctoPrintClient
                OctoPrintClient.instance.configure()
                WatchBackgroundRefreshCoordinator.run(
                    refreshDeadline: WatchBackgroundRefreshCoordinator.refreshDeadline,
                    installExpirationHandler: { handler in
                        backgroundTask.expirationHandler = handler
                    },
                    clearExpirationHandler: {
                        backgroundTask.expirationHandler = nil
                    },
                    startRefresh: { isActive, done in
                        // Refresh printer status first so cold wakes learn active print progress
                        // before scheduling the next refresh (15m printing vs 60m idle).
                        PanelManager.instance.refresh(forceRefresh: false, isBackground: true, shouldContinue: isActive) { _ in
                            done()
                        }
                    },
                    finalize: { done in
                        // Wait for WatchKit acceptance (and retry once on rejection) inside the
                        // remaining coordinator window before completing the background task.
                        cancelScheduleWait = WatchBackgroundRefreshScheduler.shared.ensureScheduled(
                            endingRefreshCycleID: refreshCycleID,
                            fallbackCompletion: PanelManager.instance.latestCompletion,
                            hasDefaultPrinter: PrinterManager.instance.defaultPrinter() != nil,
                            completion: done
                        )
                    },
                    onComplete: { outcome in
                        cancelScheduleWait?()
                        cancelScheduleWait = nil
                        if outcome != .refreshed {
                            NSLog("Background refresh task completed early (\(outcome))")
                            // Best-effort rearm if the task expired before `finalize` ran;
                            // no-op when a schedule is already accepted, in flight, or capped.
                            WatchBackgroundRefreshScheduler.shared.rearmIfNeeded(
                                endingRefreshCycleID: refreshCycleID,
                                fallbackCompletion: PanelManager.instance.latestCompletion,
                                hasDefaultPrinter: PrinterManager.instance.defaultPrinter() != nil
                            )
                        }
                        // Be sure to complete the background task once you're done.
                        backgroundTask.setTaskCompletedWithSnapshot(false)
                    }
                )
            case let snapshotTask as WKSnapshotRefreshBackgroundTask:
                // Snapshot tasks have a unique completion call, make sure to set your expiration date
                snapshotTask.setTaskCompleted(restoredDefaultState: true, estimatedSnapshotExpiration: Date.distantFuture, userInfo: nil)
            case let connectivityTask as WKWatchConnectivityRefreshBackgroundTask:
                var cancelWait: (() -> Void)?
                WatchBackgroundRefreshCoordinator.run(
                    installExpirationHandler: { handler in
                        connectivityTask.expirationHandler = handler
                    },
                    clearExpirationHandler: {
                        connectivityTask.expirationHandler = nil
                    },
                    startRefresh: { isActive, done in
                        cancelWait = WatchSessionManager.instance.waitForPendingBackgroundTransfers(
                            isActive: isActive,
                            completion: done
                        )
                    },
                    onComplete: { outcome in
                        cancelWait?()
                        cancelWait = nil
                        if outcome != .refreshed {
                            NSLog("WatchConnectivity background task completed early (\(outcome))")
                        }
                        // Be sure to complete the connectivity task once you’re done.
                        connectivityTask.setTaskCompletedWithSnapshot(false)
                    }
                )
            case let urlSessionTask as WKURLSessionRefreshBackgroundTask:
                // Be sure to complete the URL session task once you’re done.
                urlSessionTask.setTaskCompletedWithSnapshot(false)
            case let relevantShortcutTask as WKRelevantShortcutRefreshBackgroundTask:
                // Be sure to complete the relevant-shortcut task once you're done.
                relevantShortcutTask.setTaskCompletedWithSnapshot(false)
            case let intentDidRunTask as WKIntentDidRunRefreshBackgroundTask:
                // Be sure to complete the intent-did-run task once you're done.
                intentDidRunTask.setTaskCompletedWithSnapshot(false)
            default:
                // make sure to complete unhandled task types
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }

}
