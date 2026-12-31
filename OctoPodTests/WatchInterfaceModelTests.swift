import XCTest

final class WatchInterfaceModelTests: XCTestCase {
    /// Success and expiration paths are not asserting the coordinator cutoff.
    /// A short deadline turns a delayed callback on a loaded runner into `.timedOut`.
    private let successPathDeadline: TimeInterval = 30

    func testInitialPageUsesPanelWhenPrintersExist() {
        XCTAssertEqual(WatchPage.initial(printerCount: 0), .printers)
        XCTAssertEqual(WatchPage.initial(printerCount: 2), .panel)
    }

    func testPrintersSortByPositionThenNameAndHideRefreshWhenEmpty() {
        let printers: [[String: Any]] = [
            printer(name: "Zulu", position: 1, isDefault: false),
            printer(name: "Mike", position: nil, isDefault: false),
            printer(name: "Alpha", position: 1, isDefault: true),
            printer(name: "Bravo", position: 2, isDefault: false)
        ]

        let state = WatchPrinterList.state(for: printers)

        XCTAssertEqual(state.rows.map(\.name), ["Mike", "Alpha", "Zulu", "Bravo"])
        XCTAssertEqual(state.rows.map(\.isDefault), [false, true, false, false])
        XCTAssertFalse(state.showsSyncPrompt)
        XCTAssertTrue(state.showsRefresh)

        let empty = WatchPrinterList.state(for: [])
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertTrue(empty.showsSyncPrompt)
        XCTAssertFalse(empty.showsRefresh)
    }

    func testPanelPrintingPausedAndOperationalButtons() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        var panel = WatchPanelState()
        panel.apply(panelInfo: printingPayload(printer: "printing", completion: 12.34, secondsLeft: 3661), screenWidth: 200, calendar: calendar)

        XCTAssertFalse(panel.showsError)
        XCTAssertEqual(panel.stateText, "Printing")
        XCTAssertEqual(panel.completionText, "12.3%")
        XCTAssertEqual(panel.timeLeftText, "About 1h 1m")
        XCTAssertEqual(panel.bedTempText, "60.0 C")
        XCTAssertEqual(panel.tool0Text, "210.5 C")
        XCTAssertTrue(panel.jobButtons.showsGroup)
        XCTAssertFalse(panel.jobButtons.showsResume)
        XCTAssertTrue(panel.jobButtons.showsPause)
        XCTAssertTrue(panel.jobButtons.showsCancel)

        panel.apply(panelInfo: ["printer": "paused", "state": "Paused"])
        XCTAssertTrue(panel.jobButtons.showsResume)
        XCTAssertFalse(panel.jobButtons.showsPause)
        XCTAssertTrue(panel.jobButtons.showsCancel)
        XCTAssertEqual(panel.completionText, "12.3%")

        panel.apply(panelInfo: ["printer": "operational", "state": "Operational"])
        XCTAssertEqual(panel.jobButtons, .hidden)
        XCTAssertNil(panel.completionText)
        XCTAssertNil(panel.timeLeftText)
        XCTAssertNil(panel.etaText)
    }

    func testPanelKeepsJobButtonsForIntermediatePrinterStates() {
        var panel = WatchPanelState()
        panel.apply(panelInfo: ["printer": "printing"])
        panel.apply(panelInfo: ["printer": "pausing", "state": "Pausing"])

        XCTAssertTrue(panel.jobButtons.showsGroup)
        XCTAssertFalse(panel.jobButtons.showsResume)
        XCTAssertTrue(panel.jobButtons.showsPause)
        XCTAssertTrue(panel.jobButtons.showsCancel)

        panel.apply(panelInfo: ["printer": "operational"])
        panel.apply(panelInfo: ["printer": "cancelling", "completion": 4.0])

        XCTAssertTrue(panel.jobButtons.showsGroup)
        XCTAssertFalse(panel.jobButtons.showsResume)
        XCTAssertFalse(panel.jobButtons.showsPause)
        XCTAssertFalse(panel.jobButtons.showsCancel)
        XCTAssertEqual(panel.completionText, "4.0%")
    }

    func testPanelErrorClearsFieldsAndCanStillShowPalette() {
        var panel = WatchPanelState()
        panel.apply(panelInfo: printingPayload(printer: "printing", completion: 10, secondsLeft: 60))
        panel.apply(panelInfo: [
            "error": "Connection failed",
            "palette2LastPing": "1s",
            "palette2LastVariation": "0.2",
            "palette2MaxVariation": "1.0"
        ])

        XCTAssertTrue(panel.showsError)
        XCTAssertEqual(panel.errorText, "Connection failed")
        XCTAssertNil(panel.stateText)
        XCTAssertNil(panel.completionText)
        XCTAssertEqual(panel.bedTempText, "    ")
        XCTAssertEqual(panel.tool0Text, "     ")
        XCTAssertFalse(panel.row1.visible)
        XCTAssertFalse(panel.row1.leading.enabled)
        XCTAssertEqual(panel.jobButtons, .hidden)
        XCTAssertTrue(panel.showsPalette2)
        XCTAssertEqual(panel.palette2LastPing, "1s")
        XCTAssertEqual(panel.palette2LastVariance, "0.2")
    }

    func testPanelToolRowsStayPutWhenTool0IsMissingAndOfflineStateIsShortened() {
        var panel = WatchPanelState()
        panel.apply(panelInfo: [
            "tool0Temp": 200.0,
            "tool1Temp": 201.0,
            "chamberTemp": 40.0,
            "tool2Temp": 202.0,
            "tool4Temp": 204.0,
            "state": "Offline (Error: timeout)"
        ])

        XCTAssertEqual(panel.stateText, "Offline")
        XCTAssertTrue(panel.row1.visible)
        XCTAssertEqual(panel.row1.leading.text, "201.0 C")
        XCTAssertTrue(panel.row1.leading.enabled)
        XCTAssertEqual(panel.row1.trailing.text, "40.0 C")
        XCTAssertTrue(panel.row1.trailing.enabled)
        XCTAssertTrue(panel.row2.visible)
        XCTAssertEqual(panel.row2.leading.text, "202.0 C")
        XCTAssertFalse(panel.row2.trailing.enabled)
        XCTAssertTrue(panel.row3.visible)
        XCTAssertEqual(panel.row3.leading.text, "204.0 C")

        panel.apply(panelInfo: ["state": "Printing", "bedTemp": 55.0])
        XCTAssertEqual(panel.tool0Text, "200.0 C")
        XCTAssertEqual(panel.row1.leading.text, "201.0 C")
        XCTAssertTrue(panel.row1.visible)
        XCTAssertEqual(panel.bedTempText, "55.0 C")
    }

    func testPanelStringTimeLeftAndClearFields() {
        var panel = WatchPanelState()
        panel.apply(panelInfo: ["printTimeLeft": "soon", "printer": "printing"])
        XCTAssertEqual(panel.timeLeftText, "soon")
        XCTAssertNil(panel.etaText)

        panel.clearFields()
        XCTAssertNil(panel.stateText)
        XCTAssertNil(panel.bedTempText)
        XCTAssertEqual(panel.tool0Text, "     ")
        XCTAssertEqual(panel.row1.leading.text, "     ")
        XCTAssertTrue(panel.jobButtons.showsPause)
    }

    func testPanelHidesButtonsWhenPrinterValueIsMissing() {
        var panel = WatchPanelState()
        panel.apply(panelInfo: ["printer": "printing"])
        panel.apply(panelInfo: ["state": "Offline"])
        XCTAssertEqual(panel.jobButtons, .hidden)
        XCTAssertEqual(panel.stateText, "Offline")
    }

    func testPanelCacheIsFreshForUnderTenWholeSeconds() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(WatchPanelCache.isFresh(lastRefresh: start, now: start.addingTimeInterval(9.9)))
        XCTAssertFalse(WatchPanelCache.isFresh(lastRefresh: start, now: start.addingTimeInterval(10)))
    }

    func testCameraPagingClampsAndChoosesDirectOrHLSFallback() {
        XCTAssertEqual(WatchCameraPage.controls(count: 0, index: 3), WatchCameraPage.empty)
        XCTAssertEqual(
            WatchCameraPage.controls(count: 1, index: 0),
            WatchCameraControls(index: 0, showsPrevious: false, showsNext: false, showsImage: true, cameraId: "0")
        )
        XCTAssertEqual(
            WatchCameraPage.controls(count: 3, index: 1),
            WatchCameraControls(index: 1, showsPrevious: true, showsNext: true, showsImage: true, cameraId: "1")
        )
        XCTAssertEqual(WatchCameraPage.controls(count: 2, index: 5).index, 0)
        XCTAssertEqual(WatchCameraPage.controls(count: 3, index: 2).showsNext, false)

        XCTAssertEqual(WatchCameraPage.fallback(for: "http://printer/cam.m3u8"), .unsupportedHLS)
        XCTAssertEqual(WatchCameraPage.fallback(for: "http://printer/cam.jpg"), .direct)
        XCTAssertFalse(WatchTimeFormatting.isHLS(url: "http://printer/stream"))
    }

    func testPanelRefreshesWhenSceneReturnsToActiveAndSkipsLaunchAndPageSelection() {
        // PanelScreen.handleAppear / handleScene call this before activate().
        var panel = WatchPanelLifecycle()

        // Launch refreshes from appearance. The initial active scene is that same launch.
        XCTAssertTrue(panel.appear())
        XCTAssertFalse(panel.sceneChanged(to: .active, panelSelected: true))
        XCTAssertFalse(panel.sceneChanged(to: .active, panelSelected: true))

        // onChange does not emit the phase already in effect, so background can be the first scene event.
        XCTAssertFalse(panel.sceneChanged(to: .background, panelSelected: true))
        XCTAssertTrue(panel.sceneChanged(to: .active, panelSelected: true))
        XCTAssertFalse(panel.sceneChanged(to: .inactive, panelSelected: true))
        XCTAssertTrue(panel.sceneChanged(to: .active, panelSelected: true))

        // Coming forward on another page does not refresh Panel. Selecting Panel is appearance only.
        XCTAssertFalse(panel.sceneChanged(to: .background, panelSelected: false))
        XCTAssertFalse(panel.sceneChanged(to: .active, panelSelected: false))
        XCTAssertTrue(panel.appear())
        XCTAssertFalse(panel.sceneChanged(to: .active, panelSelected: true))

        // An active event that arrives before the page has appeared is not a refresh.
        var early = WatchPanelLifecycle()
        XCTAssertFalse(early.sceneChanged(to: .active, panelSelected: true))
        XCTAssertTrue(early.appear())
        XCTAssertFalse(early.sceneChanged(to: .active, panelSelected: true))
        XCTAssertFalse(early.sceneChanged(to: .background, panelSelected: true))
        XCTAssertTrue(early.sceneChanged(to: .active, panelSelected: true))
    }

    func testPhoneFileMatchesTokenBeforeAcknowledgment() {
        // CamerasScreen.imageReceived calls matches before it changes the image, error, or refresh state.
        // The iPhone echoes cameraId unchanged, so the file can arrive before the reply.
        var phone = WatchCameraPhoneSession()
        phone.start(token: "token-a")
        XCTAssertTrue(phone.matches("token-a"))
        XCTAssertFalse(phone.matches("0"))

        phone.start(token: "token-b")
        XCTAssertFalse(phone.matches("token-a"))
        XCTAssertTrue(phone.matches("token-b"))

        // A → B → A and a printer that reuses camera index 0 each get a new token.
        phone.start(token: "token-a2")
        XCTAssertTrue(phone.matches("token-a2"))
        XCTAssertFalse(phone.matches("token-a"))
        XCTAssertFalse(phone.matches("token-b"))
        phone.start(token: "token-printer")
        XCTAssertTrue(phone.matches("token-printer"))
        XCTAssertFalse(phone.matches("token-a2"))
    }

    func testSameCameraRefreshRejectsThePreviousPhoneFile() {
        var phone = WatchCameraPhoneSession()
        phone.start(token: "refresh-1")
        XCTAssertTrue(phone.matches("refresh-1"))
        phone.start(token: "refresh-2")
        XCTAssertFalse(phone.matches("refresh-1"))
        XCTAssertTrue(phone.matches("refresh-2"))

        // Direct playback cancels the phone request, so its file cannot update that stream.
        phone.cancel("refresh-2")
        XCTAssertFalse(phone.matches("refresh-2"))
        phone.cancel("refresh-1")
        XCTAssertNil(phone.token)
    }

    func testFileReadErrorKeepsTheCurrentTokenAndIgnoresAStaleOne() {
        // PrinterManager.fileReceived uses this before it changes the image.
        let current = WatchCameraFile.event(metadata: ["cameraId": "refresh-2"], readFailed: true)
        let stale = WatchCameraFile.event(metadata: ["cameraId": "refresh-1"], readFailed: true)
        let legacyIndex = WatchCameraFile.event(metadata: ["cameraId": "0"], readFailed: false)
        let missing = WatchCameraFile.event(metadata: nil, readFailed: true)
        let notAString = WatchCameraFile.event(metadata: ["cameraId": 0], readFailed: true)

        XCTAssertEqual(current, .deliver(token: "refresh-2", failed: true))
        XCTAssertEqual(stale, .deliver(token: "refresh-1", failed: true))
        XCTAssertEqual(legacyIndex, .deliver(token: "0", failed: false))
        XCTAssertEqual(missing, .ignored)
        XCTAssertEqual(notAString, .ignored)

        var phone = WatchCameraPhoneSession()
        phone.start(token: "refresh-2")
        guard case let .deliver(currentToken, currentFailed) = current,
              case let .deliver(staleToken, staleFailed) = stale else {
            return XCTFail("Expected both read errors to keep their tokens")
        }
        XCTAssertTrue(currentFailed)
        XCTAssertTrue(staleFailed)
        XCTAssertTrue(phone.matches(currentToken))
        XCTAssertFalse(phone.matches(staleToken))
    }

    func testLateCameraCallbackCannotUpdateOrStopANewerStream() {
        var playback = WatchCameraPlayback()
        let cameraA = playback.token
        playback.invalidate()
        let cameraB = playback.token

        XCTAssertNotEqual(cameraA, cameraB)
        XCTAssertFalse(playback.isCurrent(cameraA))
        XCTAssertTrue(playback.isCurrent(cameraB))
        XCTAssertFalse(WatchCameraPage.isSelected("0", selectedCameraId: "1"))
        XCTAssertTrue(WatchCameraPage.isSelected("1", selectedCameraId: "1"))
    }

    func testTimeLeftOmitsMinutesOnlyForLongDurationsOn38mmAndETAUsesTheInjectedClock() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        XCTAssertEqual(WatchTimeFormatting.timeLeft(seconds: 0, includeMinutes: true, calendar: calendar), "")
        XCTAssertEqual(WatchTimeFormatting.timeLeft(seconds: -4, includeMinutes: true, calendar: calendar), "Unknown")
        XCTAssertEqual(WatchTimeFormatting.timeLeft(seconds: 90061, includeMinutes: true, calendar: calendar), "About 1d 1h 1m")
        XCTAssertEqual(WatchTimeFormatting.timeLeft(seconds: 90061, includeMinutes: false, calendar: calendar), "About 1d 1h")
        XCTAssertFalse(WatchTimeFormatting.includeMinutes(screenWidth: 136, seconds: 90061))
        XCTAssertTrue(WatchTimeFormatting.includeMinutes(screenWidth: 136, seconds: 3600))
        XCTAssertTrue(WatchTimeFormatting.includeMinutes(screenWidth: 184, seconds: 90061))

        XCTAssertEqual(WatchTimeFormatting.eta(seconds: 0, now: now, calendar: calendar), "")
        XCTAssertEqual(WatchTimeFormatting.eta(seconds: -1, now: now, calendar: calendar), "Unknown")
        XCTAssertEqual(WatchTimeFormatting.eta(seconds: 3600, now: now, calendar: calendar), "11:13\u{202F}PM")
        XCTAssertEqual(WatchTimeFormatting.eta(seconds: 7200, now: now, calendar: calendar), "11/15/23, 12:13\u{202F}AM")
    }

    func testBackgroundRefreshSafetyDeadlineCompletesHangingTaskOnceOnMainThread() {
        XCTAssertLessThanOrEqual(WatchBackgroundRefreshCoordinator.safetyDeadline, 8)

        let completed = expectation(description: "background task completed by deadline")
        var outcomes: [WatchBackgroundRefreshOutcome] = []
        var completedOnMain = false
        var expirationHandler: (() -> Void)?
        var backgroundIsActive: (() -> Bool)?
        var lateRefreshDone: (() -> Void)?

        WatchBackgroundRefreshCoordinator.run(
            deadline: 0.1,
            installExpirationHandler: { expirationHandler = $0 },
            clearExpirationHandler: { expirationHandler = nil },
            startRefresh: { isActive, done in
                XCTAssertTrue(isActive())
                // Simulate a hanging WCSession.sendMessage or dropped callback
                backgroundIsActive = isActive
                lateRefreshDone = done
            },
            onComplete: { outcome in
                completedOnMain = Thread.isMainThread
                outcomes.append(outcome)
                completed.fulfill()
            }
        )

        wait(for: [completed], timeout: 5)
        // After deadline completion, isActive is false (blocking late fallback/publication)
        XCTAssertEqual(backgroundIsActive?(), false)
        // Late callback arriving after the safety deadline must not double-complete the task
        lateRefreshDone?()

        XCTAssertTrue(completedOnMain)
        XCTAssertEqual(outcomes, [.timedOut])
        XCTAssertNil(expirationHandler)
    }

    func testBackgroundRefreshExpirationHandlerCompletesTaskOnceAndIgnoresLateCallback() {
        let completed = expectation(description: "background task completed by expiration")
        var outcomes: [WatchBackgroundRefreshOutcome] = []
        var completedOnMain = false
        var expirationHandler: (() -> Void)?
        var backgroundIsActive: (() -> Bool)?
        var lateRefreshDone: (() -> Void)?

        WatchBackgroundRefreshCoordinator.run(
            deadline: successPathDeadline,
            installExpirationHandler: { expirationHandler = $0 },
            clearExpirationHandler: { expirationHandler = nil },
            startRefresh: { isActive, done in
                backgroundIsActive = isActive
                lateRefreshDone = done
            },
            onComplete: { outcome in
                completedOnMain = Thread.isMainThread
                outcomes.append(outcome)
                completed.fulfill()
            }
        )

        XCTAssertNotNil(expirationHandler)
        DispatchQueue.global(qos: .userInitiated).async {
            expirationHandler?()
        }
        wait(for: [completed], timeout: 15)
        XCTAssertEqual(backgroundIsActive?(), false)
        lateRefreshDone?()

        XCTAssertTrue(completedOnMain)
        XCTAssertEqual(outcomes, [.expired])
        XCTAssertNil(expirationHandler)
    }

    func testBackgroundRefreshNormalAsyncAndSyncCompletionRunOnMainAndCancelTimer() {
        var syncOutcomes: [WatchBackgroundRefreshOutcome] = []
        var syncExpiration: (() -> Void)?

        WatchBackgroundRefreshCoordinator.run(
            deadline: 0.05,
            installExpirationHandler: { syncExpiration = $0 },
            clearExpirationHandler: { syncExpiration = nil },
            startRefresh: { isActive, done in
                XCTAssertTrue(isActive())
                // Synchronous completion (e.g., cached panel info < 10s old or no default printer)
                done()
                done()
            },
            onComplete: { outcome in
                XCTAssertTrue(Thread.isMainThread)
                syncOutcomes.append(outcome)
            }
        )

        // Wait past the cancelled 0.05s deadline to confirm the timer cannot fire again
        let settle = expectation(description: "cancelled timer does not refire")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            settle.fulfill()
        }
        wait(for: [settle], timeout: 5)

        XCTAssertEqual(syncOutcomes, [.refreshed])
        XCTAssertNil(syncExpiration)

        // Async completion from a background thread must hop to main for setTaskCompletedWithSnapshot
        let asyncCompleted = expectation(description: "background callback completes on main")
        var asyncOutcomes: [WatchBackgroundRefreshOutcome] = []
        var asyncOnMain = false
        WatchBackgroundRefreshCoordinator.run(
            deadline: successPathDeadline,
            installExpirationHandler: { _ in },
            clearExpirationHandler: {},
            startRefresh: { isActive, done in
                DispatchQueue.global(qos: .userInitiated).async {
                    XCTAssertTrue(isActive())
                    done()
                }
            },
            onComplete: { outcome in
                asyncOnMain = Thread.isMainThread
                asyncOutcomes.append(outcome)
                asyncCompleted.fulfill()
            }
        )
        wait(for: [asyncCompleted], timeout: 15)
        XCTAssertTrue(asyncOnMain)
        XCTAssertEqual(asyncOutcomes, [.refreshed])
    }

    func testTimedOutOrOlderBackgroundReplyCannotOverwriteNewerForegroundResult() {
        var gate = WatchPanelRefreshGate()
        let timedOut = expectation(description: "background refresh timed out")
        var backgroundIsActive: (() -> Bool)?
        var backgroundGeneration: UInt64 = 0

        WatchBackgroundRefreshCoordinator.run(
            deadline: 0.05,
            installExpirationHandler: { _ in },
            clearExpirationHandler: {},
            startRefresh: { isActive, _ in
                backgroundIsActive = isActive
                backgroundGeneration = gate.beginRefresh()
            },
            onComplete: { _ in
                timedOut.fulfill()
            }
        )

        wait(for: [timedOut], timeout: 5)

        // A newer foreground refresh succeeds after the background task timed out
        let foregroundGeneration = gate.beginRefresh()
        XCTAssertEqual(
            gate.action(generation: foregroundGeneration, isBackground: false, isError: false, isPartial: false, isActive: true),
            .updatePanel
        )

        // Late background reply arrives afterwards: blocked both by isActive == false and generation order
        XCTAssertEqual(backgroundIsActive?(), false)
        XCTAssertEqual(
            gate.action(
                generation: backgroundGeneration,
                isBackground: true,
                isError: false,
                isPartial: false,
                isActive: backgroundIsActive?() ?? false
            ),
            .ignore
        )

        // Even while still active, an older background refresh cannot overwrite a newer applied foreground result
        let slowBackground = gate.beginRefresh()
        let fastForeground = gate.beginRefresh()
        XCTAssertEqual(
            gate.action(generation: fastForeground, isBackground: false, isError: false, isPartial: false, isActive: true),
            .updatePanel
        )
        XCTAssertEqual(
            gate.action(generation: slowBackground, isBackground: true, isError: false, isPartial: false, isActive: true),
            .ignore
        )
    }

    func testBackgroundErrorOrPartialReplyCannotOverwriteOrBlockForegroundPanelState() {
        var gate = WatchPanelRefreshGate()

        // Arrival order 1: Foreground starts, newer background error returns first -> foreground still applies
        let foreground1 = gate.beginRefresh()
        let backgroundError = gate.beginRefresh()
        XCTAssertEqual(
            gate.action(generation: backgroundError, isBackground: true, isError: true, isPartial: true, isActive: true),
            .ignore
        )
        XCTAssertEqual(
            gate.action(generation: foreground1, isBackground: false, isError: false, isPartial: false, isActive: true),
            .updatePanel
        )

        // Arrival order 2: Foreground starts, newer job-only background reply arrives first ->
        // updates complications only, and in-flight foreground full result still updates panel
        let foreground2 = gate.beginRefresh()
        let backgroundPartialFirst = gate.beginRefresh()
        XCTAssertEqual(
            gate.action(generation: backgroundPartialFirst, isBackground: true, isError: false, isPartial: true, isActive: true),
            .updateComplicationsOnly
        )
        XCTAssertEqual(
            gate.action(generation: foreground2, isBackground: false, isError: false, isPartial: false, isActive: true),
            .updatePanel
        )

        // Arrival order 3 (reverse): Complete foreground result is already applied, then a newer job-only
        // background reply arrives -> updates complications only so complete panel cache/controls stay intact
        let backgroundPartialAfterForeground = gate.beginRefresh()
        XCTAssertEqual(
            gate.action(generation: backgroundPartialAfterForeground, isBackground: true, isError: false, isPartial: true, isActive: true),
            .updateComplicationsOnly
        )

        // Full (non-partial) newer background reply still updates panel normally
        let backgroundFull = gate.beginRefresh()
        XCTAssertEqual(
            gate.action(generation: backgroundFull, isBackground: true, isError: false, isPartial: false, isActive: true),
            .updatePanel
        )

        // Foreground errors still display to the user when they are the latest foreground refresh
        let foregroundError = gate.beginRefresh()
        XCTAssertEqual(
            gate.action(generation: foregroundError, isBackground: false, isError: true, isPartial: true, isActive: true),
            .updatePanel
        )
        XCTAssertEqual(
            gate.action(generation: foreground2, isBackground: false, isError: false, isPartial: false, isActive: true),
            .ignore
        )

        // A newer complete background reply must win over an older in-flight foreground reply.
        let staleForeground = gate.beginRefresh()
        let newerBackground = gate.beginRefresh()
        XCTAssertEqual(
            gate.action(generation: newerBackground, isBackground: true, isError: false, isPartial: false, isActive: true),
            .updatePanel
        )
        XCTAssertEqual(
            gate.action(generation: staleForeground, isBackground: false, isError: false, isPartial: false, isActive: true),
            .ignore
        )

        // Complication state normalization matches ComplicationController.panelInfoUpdate
        XCTAssertEqual(WatchComplicationState.normalizedState(from: "Printing from SD"), "Printing")
        XCTAssertEqual(WatchComplicationState.normalizedState(from: "Offline (Error: timeout)"), "Offline")
        XCTAssertEqual(WatchComplicationState.normalizedState(from: "Operational"), "Operational")
        XCTAssertEqual(WatchComplicationState.normalizedState(from: "Paused"), "Paused")
        XCTAssertNil(WatchComplicationState.normalizedState(from: "Connecting"))
    }

    func testComplicationOrderingUsesLastReplyThatActuallyUpdatedComplications() {
        // Case 1: Newer job-only background reply reports a non-complication state (e.g. "Pausing") ->
        // must NOT block an in-flight foreground reply with a usable state from updating complications.
        var gate = WatchPanelRefreshGate()
        let foreground = gate.beginRefresh()
        let pausingBackground = gate.beginRefresh()
        XCTAssertNil(WatchComplicationState.normalizedState(from: "Pausing"))
        XCTAssertEqual(
            gate.action(
                generation: pausingBackground,
                isBackground: true,
                isError: false,
                isPartial: true,
                isActive: true,
                hasComplicationState: false
            ),
            .ignore
        )
        XCTAssertFalse(gate.didApplyComplications(generation: pausingBackground))
        XCTAssertEqual(
            gate.action(
                generation: foreground,
                isBackground: false,
                isError: false,
                isPartial: false,
                isActive: true,
                hasComplicationState: true
            ),
            .updatePanel
        )
        XCTAssertTrue(gate.didApplyComplications(generation: foreground))

        // Case 2: Newer job-only background reply DOES update complications (42.5%) ->
        // older in-flight foreground reply still fills the panel without rolling back complications.
        let olderForeground = gate.beginRefresh()
        let newerJobBackground = gate.beginRefresh()
        XCTAssertEqual(
            gate.action(
                generation: newerJobBackground,
                isBackground: true,
                isError: false,
                isPartial: true,
                isActive: true,
                hasComplicationState: true
            ),
            .updateComplicationsOnly
        )
        XCTAssertTrue(gate.didApplyComplications(generation: newerJobBackground))
        XCTAssertEqual(
            gate.action(
                generation: olderForeground,
                isBackground: false,
                isError: false,
                isPartial: false,
                isActive: true,
                hasComplicationState: true
            ),
            .updatePanel
        )
        XCTAssertFalse(gate.didApplyComplications(generation: olderForeground))

        // Case 3: Printer switch invalidates all in-flight refreshes.
        let preSwitchForeground = gate.beginRefresh()
        let preSwitchBackground = gate.beginRefresh()
        gate.invalidate()
        XCTAssertEqual(
            gate.action(generation: preSwitchForeground, isBackground: false, isError: false, isPartial: false, isActive: true),
            .ignore
        )
        XCTAssertEqual(
            gate.action(generation: preSwitchBackground, isBackground: true, isError: false, isPartial: true, isActive: true),
            .ignore
        )
    }

    func testBackgroundReplyCanUpdateComplicationAfterNewerPanelError() {
        for isPartial in [false, true] {
            var gate = WatchPanelRefreshGate()
            let background = gate.beginRefresh()
            let foreground = gate.beginRefresh()
            XCTAssertEqual(
                gate.action(generation: foreground, isBackground: false, isError: true, isPartial: true, isActive: true),
                .updatePanel
            )
            XCTAssertEqual(
                gate.action(generation: background, isBackground: true, isError: false, isPartial: isPartial, isActive: true),
                .updateComplicationsOnly
            )
            XCTAssertTrue(gate.didApplyComplications(generation: background))
        }
    }

    func testBackgroundRefreshScheduleRearmsAfterFailedOrColdLaunchTasksWithoutDoubleScheduling() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var schedule = WatchBackgroundRefreshSchedule()

        // Cold launch: background task is consumed before ComplicationController ever scheduled
        schedule.markTaskConsumed()
        let coldIdle = try XCTUnwrap(schedule.beginRearmIfNeeded(fallbackCompletion: nil, now: t0))
        XCTAssertEqual(coldIdle.minutes, 60)
        XCTAssertEqual(coldIdle.date, t0.addingTimeInterval(3600))
        XCTAssertTrue(schedule.hasInFlightRequest)
        XCTAssertFalse(schedule.hasAcceptedSchedule(at: t0))
        let coldDone = schedule.finishSchedule(id: coldIdle.id, succeeded: true, now: t0)
        XCTAssertTrue(coldDone.matched)
        XCTAssertNil(coldDone.nextRequest)
        XCTAssertTrue(schedule.hasAcceptedSchedule(forMinutes: 60, at: t0))
        XCTAssertFalse(schedule.hasInFlightRequest)

        // Cold launch with job-only active print completion (42.5%) -> 15 min, then finished (100%) -> 60 min
        var coldPrintingSchedule = WatchBackgroundRefreshSchedule()
        coldPrintingSchedule.markTaskConsumed(token: "previous-process-token")
        let coldPrinting = try XCTUnwrap(coldPrintingSchedule.beginRearmIfNeeded(fallbackCompletion: 42.5, now: t0))
        XCTAssertEqual(coldPrinting.minutes, 15)
        XCTAssertNil(coldPrintingSchedule.finishSchedule(id: coldPrinting.id, succeeded: true, now: t0).nextRequest)
        coldPrintingSchedule.markTaskConsumed(token: coldPrinting.token)
        let coldFinished = try XCTUnwrap(coldPrintingSchedule.beginRearmIfNeeded(fallbackCompletion: 100.0, now: t0.addingTimeInterval(15 * 60)))
        XCTAssertEqual(coldFinished.minutes, 60)

        // Warm launch: ComplicationController schedules 15m while printing; duplicate schedule is skipped
        var warm = WatchBackgroundRefreshSchedule()
        let first = try XCTUnwrap(warm.beginSchedule(completion: 50.0, now: t0))
        XCTAssertEqual(first.minutes, 15)
        XCTAssertNil(warm.beginSchedule(completion: 55.0, now: t0.addingTimeInterval(60)))
        XCTAssertNil(warm.finishSchedule(id: first.id, succeeded: true, now: t0.addingTimeInterval(60)).nextRequest)

        // watchOS delivers task 2 minutes early (before acceptedDate), then refresh fails/times out
        let earlyFire = t0.addingTimeInterval(13 * 60)
        warm.markTaskConsumed(token: first.token)
        // Rearm uses lastKnownCompletion (55.0 -> 15m) when latestCompletion is nil (e.g. failed refresh)
        let rearmed = try XCTUnwrap(warm.beginRearmIfNeeded(fallbackCompletion: nil, now: earlyFire))
        XCTAssertEqual(rearmed.minutes, 15)
        XCTAssertEqual(rearmed.date, earlyFire.addingTimeInterval(15 * 60))
        XCTAssertNil(warm.finishSchedule(id: rearmed.id, succeeded: true, now: earlyFire).nextRequest)

        // Removing the last printer clears remembered printing cadence back to 60m
        warm.markTaskConsumed(token: rearmed.token)
        let noPrinterRearm = try XCTUnwrap(warm.beginRearmIfNeeded(fallbackCompletion: nil, hasDefaultPrinter: false, now: earlyFire.addingTimeInterval(60)))
        XCTAssertEqual(noPrinterRearm.minutes, 60)
        XCTAssertNil(warm.lastKnownCompletion)
        XCTAssertNil(warm.finishSchedule(id: noPrinterRearm.id, succeeded: true, now: earlyFire.addingTimeInterval(60)).nextRequest)

        // If refresh succeeded and ComplicationController submitted a request that is accepted, rearm is a no-op
        let nextFire = earlyFire.addingTimeInterval(15 * 60)
        warm.markTaskConsumed(token: noPrinterRearm.token)
        let scheduledDuringRefresh = try XCTUnwrap(warm.beginSchedule(completion: 100.0, now: nextFire))
        XCTAssertEqual(scheduledDuringRefresh.minutes, 60)
        XCTAssertNil(warm.beginRearmIfNeeded(fallbackCompletion: nil, now: nextFire.addingTimeInterval(1)))
        XCTAssertNil(warm.finishSchedule(id: scheduledDuringRefresh.id, succeeded: true, now: nextFire.addingTimeInterval(1)).nextRequest)
        XCTAssertTrue(warm.hasAcceptedSchedule(forMinutes: 60, at: nextFire.addingTimeInterval(1)))
        XCTAssertNil(warm.beginRearmIfNeeded(fallbackCompletion: nil, now: nextFire.addingTimeInterval(1)))
        XCTAssertEqual(warm.lastKnownCompletion, 100.0)
    }

    func testBackgroundRefreshSchedulePreservesAcceptedSuccessorAndCapsRetries() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Case 1: Expiration while a newly learned cadence change (60m -> 15m) arrives must NOT
        // cancel the already-accepted 60m successor; the learned 15m cadence applies on the next wake.
        var schedule = WatchBackgroundRefreshSchedule()
        schedule.markTaskConsumed()
        let prearm = try XCTUnwrap(schedule.beginRearmIfNeeded(fallbackCompletion: nil, now: t0))
        XCTAssertEqual(prearm.minutes, 60)
        XCTAssertNil(schedule.finishSchedule(id: prearm.id, succeeded: true, now: t0.addingTimeInterval(0.1)).nextRequest)
        XCTAssertTrue(schedule.hasAcceptedSchedule(forMinutes: 60, at: t0.addingTimeInterval(0.1)))

        let expiredExpectation = expectation(description: "Background task expires while cadence change arrives")
        var expireTask: (() -> Void)?
        var completionOutcome: WatchBackgroundRefreshOutcome?
        WatchBackgroundRefreshCoordinator.run(
            deadline: successPathDeadline,
            installExpirationHandler: { expireTask = $0 },
            clearExpirationHandler: { expireTask = nil },
            startRefresh: { _, _ in
                // Printer replies 42.5% (Printing) during the wake, then watchOS expires the task
                XCTAssertNil(schedule.beginRearmIfNeeded(fallbackCompletion: 42.5, now: t0.addingTimeInterval(1)))
                XCTAssertNil(schedule.beginSchedule(completion: 42.5, now: t0.addingTimeInterval(1.1)))
                expireTask?()
            },
            onComplete: { outcome in
                completionOutcome = outcome
                expiredExpectation.fulfill()
            }
        )
        wait(for: [expiredExpectation], timeout: 15.0)
        XCTAssertEqual(completionOutcome, .expired)
        XCTAssertFalse(schedule.hasInFlightRequest)
        // Accepted 60m successor stays untouched across expiration
        XCTAssertTrue(schedule.hasAcceptedSchedule(forMinutes: 60, at: t0.addingTimeInterval(8)))
        XCTAssertEqual(schedule.acceptedToken, prearm.token)
        XCTAssertEqual(schedule.lastKnownCompletion, 42.5)

        // Next wake fires -> consumes prearm and immediately schedules at the learned 15m cadence
        let nextWake = t0.addingTimeInterval(60 * 60)
        schedule.markTaskConsumed(token: prearm.token)
        let nextPrinting = try XCTUnwrap(schedule.beginRearmIfNeeded(fallbackCompletion: nil, now: nextWake))
        XCTAssertEqual(nextPrinting.minutes, 15)
        XCTAssertNil(schedule.finishSchedule(id: nextPrinting.id, succeeded: true, now: nextWake).nextRequest)
        XCTAssertTrue(schedule.hasAcceptedSchedule(forMinutes: 15, at: nextWake))

        // Case 2: Fast printer reply (42.5%) arrives while 60m pre-arm is STILL in flight.
        // If pre-arm fails, the single retry immediately uses the newly learned 15m cadence.
        var inFlightRetry = WatchBackgroundRefreshSchedule()
        inFlightRetry.markTaskConsumed()
        let pendingPrearm = try XCTUnwrap(inFlightRetry.beginRearmIfNeeded(fallbackCompletion: nil, now: t0))
        XCTAssertEqual(pendingPrearm.minutes, 60)
        XCTAssertNil(inFlightRetry.beginRearmIfNeeded(fallbackCompletion: 42.5, now: t0.addingTimeInterval(0.1)))
        let retryWithLearnedCadence = try XCTUnwrap(
            inFlightRetry.finishSchedule(id: pendingPrearm.id, succeeded: false, now: t0.addingTimeInterval(0.2)).nextRequest
        )
        XCTAssertEqual(retryWithLearnedCadence.minutes, 15)
        XCTAssertNil(inFlightRetry.finishSchedule(id: retryWithLearnedCadence.id, succeeded: true, now: t0.addingTimeInterval(0.3)).nextRequest)
        XCTAssertTrue(inFlightRetry.hasAcceptedSchedule(forMinutes: 15, at: t0.addingTimeInterval(0.3)))

        // Case 3: Retry budget is capped to 1 retry within the 60s cooldown, then reopens after cooldown.
        var capSchedule = WatchBackgroundRefreshSchedule()
        capSchedule.markTaskConsumed()
        let attempt1 = try XCTUnwrap(capSchedule.beginRearmIfNeeded(fallbackCompletion: nil, now: t0))
        let attempt2 = try XCTUnwrap(capSchedule.finishSchedule(id: attempt1.id, succeeded: false, now: t0.addingTimeInterval(1)).nextRequest)
        XCTAssertNil(capSchedule.finishSchedule(id: attempt2.id, succeeded: false, now: t0.addingTimeInterval(2)).nextRequest)
        // Post-refresh rearm or complication update within cooldown stays capped (no 3rd submission)
        XCTAssertNil(capSchedule.beginRearmIfNeeded(fallbackCompletion: 0, now: t0.addingTimeInterval(3)))
        XCTAssertNil(capSchedule.beginSchedule(completion: 35, now: t0.addingTimeInterval(4)))
        XCTAssertFalse(capSchedule.hasInFlightRequest)
        // After cooldown (60s), a later update can schedule again with the latest cadence (15m)
        let afterCooldown = try XCTUnwrap(capSchedule.beginSchedule(completion: 35, now: t0.addingTimeInterval(65)))
        XCTAssertEqual(afterCooldown.minutes, 15)

        // Case 4: Delivering an untagged (nil userInfo) or older task while a newer identified schedule
        // is accepted or in flight must preserve the newer schedule without redundant submissions.
        var overlapSchedule = WatchBackgroundRefreshSchedule()
        let current = try XCTUnwrap(overlapSchedule.beginSchedule(completion: 40, now: t0))
        XCTAssertNil(overlapSchedule.finishSchedule(id: current.id, succeeded: true, now: t0).nextRequest)
        overlapSchedule.markTaskConsumed(token: "older-task-token")
        XCTAssertTrue(overlapSchedule.hasAcceptedSchedule(forMinutes: 15, at: t0.addingTimeInterval(1)))
        overlapSchedule.markTaskConsumed(token: nil)
        XCTAssertTrue(overlapSchedule.hasAcceptedSchedule(forMinutes: 15, at: t0.addingTimeInterval(1)))
        XCTAssertNil(overlapSchedule.beginRearmIfNeeded(fallbackCompletion: 40, now: t0.addingTimeInterval(1)))

        // Case 5: If WatchKit delivers an in-flight task before its own acknowledgement arrives,
        // its late acknowledgement is not treated as a future successor and a fresh request is submitted.
        var fastFireSchedule = WatchBackgroundRefreshSchedule()
        let fastFire = try XCTUnwrap(fastFireSchedule.beginSchedule(completion: 40, now: t0))
        fastFireSchedule.markTaskConsumed(token: fastFire.token)
        // Printer is now idle (0%); late acknowledgement for fastFire schedules fresh 60m successor
        XCTAssertNil(fastFireSchedule.beginSchedule(completion: 0, now: t0.addingTimeInterval(1)))
        let afterFastFire = fastFireSchedule.finishSchedule(id: fastFire.id, succeeded: true, now: t0.addingTimeInterval(2))
        XCTAssertTrue(afterFastFire.matched)
        XCTAssertFalse(fastFireSchedule.hasAcceptedSchedule(at: t0.addingTimeInterval(2)))
        let freshReq = try XCTUnwrap(afterFastFire.nextRequest)
        XCTAssertEqual(freshReq.minutes, 60)
    }

    func testColdWakeActivePrintSchedules15MinutesAndHungRefreshStillSchedulesBeforeHardDeadline() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Regression (Refs #797): Cold Watch wake checks the printer BEFORE scheduling, so an
        // active print (42.5%) books 15 minutes immediately instead of locking in a 60m pre-arm.
        var coldSchedule = WatchBackgroundRefreshSchedule()
        coldSchedule.markTaskConsumed(token: "prior-process-token")
        var latestCompletion: Double?
        let coldDone = expectation(description: "Cold wake schedules 15m after learning active print")
        var coldOutcome: WatchBackgroundRefreshOutcome?
        var submittedMinutes: [Int] = []

        WatchBackgroundRefreshCoordinator.run(
            deadline: successPathDeadline,
            refreshDeadline: 15.0,
            installExpirationHandler: { _ in },
            clearExpirationHandler: {},
            startRefresh: { isActive, done in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                    XCTAssertTrue(isActive())
                    latestCompletion = 42.5
                    done()
                }
            },
            finalize: { done in
                guard let req = coldSchedule.beginRearmIfNeeded(fallbackCompletion: latestCompletion, hasDefaultPrinter: true, now: t0) else {
                    XCTFail("Expected 15m schedule request after cold-wake active print")
                    done()
                    return
                }
                submittedMinutes.append(req.minutes)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                    XCTAssertNil(coldSchedule.finishSchedule(id: req.id, succeeded: true, now: t0).nextRequest)
                    done()
                }
            },
            onComplete: { outcome in
                XCTAssertTrue(Thread.isMainThread)
                coldOutcome = outcome
                coldDone.fulfill()
            }
        )
        wait(for: [coldDone], timeout: 15.0)
        XCTAssertEqual(coldOutcome, .refreshed)
        XCTAssertEqual(submittedMinutes, [15])
        XCTAssertTrue(coldSchedule.hasAcceptedSchedule(forMinutes: 15, at: t0))

        // Hung refresh hits refreshDeadline -> flips isActive to false, runs finalize (including
        // WatchKit rejection + retry), and completes with .timedOut well before the hard deadline.
        var hungSchedule = WatchBackgroundRefreshSchedule()
        hungSchedule.markTaskConsumed()
        let hungDone = expectation(description: "Hung refresh cuts off at refreshDeadline and schedules before hard deadline")
        var hungIsActive: (() -> Bool)?
        var lateRefreshDone: (() -> Void)?
        var finalizeCalls = 0
        var hungOutcomes: [WatchBackgroundRefreshOutcome] = []
        var retryAttempted = false

        WatchBackgroundRefreshCoordinator.run(
            deadline: 2.0,
            refreshDeadline: 0.05,
            installExpirationHandler: { _ in },
            clearExpirationHandler: {},
            startRefresh: { isActive, done in
                hungIsActive = isActive
                lateRefreshDone = done
                // Intentionally never calls `done` (simulating a hung WCSession.sendMessage)
            },
            finalize: { done in
                finalizeCalls += 1
                XCTAssertEqual(hungIsActive?(), false)
                guard let req1 = hungSchedule.beginRearmIfNeeded(fallbackCompletion: nil, hasDefaultPrinter: true, now: t0) else {
                    XCTFail("Expected initial schedule request after refresh timeout")
                    done()
                    return
                }
                XCTAssertEqual(req1.minutes, 60)
                // Simulate WatchKit rejecting first submission, then accepting the single retry
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                    let retry = hungSchedule.finishSchedule(id: req1.id, succeeded: false, now: t0.addingTimeInterval(0.02)).nextRequest
                    XCTAssertNotNil(retry)
                    retryAttempted = true
                    if let retry {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
                            XCTAssertNil(hungSchedule.finishSchedule(id: retry.id, succeeded: true, now: t0.addingTimeInterval(0.04)).nextRequest)
                            done()
                        }
                    } else {
                        done()
                    }
                }
            },
            onComplete: { outcome in
                XCTAssertTrue(Thread.isMainThread)
                hungOutcomes.append(outcome)
                hungDone.fulfill()
            }
        )
        wait(for: [hungDone], timeout: 5.0)
        XCTAssertEqual(finalizeCalls, 1)
        XCTAssertTrue(retryAttempted)
        XCTAssertEqual(hungOutcomes, [.timedOut])
        XCTAssertTrue(hungSchedule.hasAcceptedSchedule(forMinutes: 60, at: t0.addingTimeInterval(0.04)))
        // Late refresh completion after refreshDeadline must not re-run finalize or double-complete
        lateRefreshDone?()
        XCTAssertEqual(finalizeCalls, 1)
        XCTAssertEqual(hungOutcomes, [.timedOut])

        // Hung finalize (WatchKit callback never returns) is still bounded by the hard deadline.
        let hungFinalizeDone = expectation(description: "Hung finalize still completes at hard deadline")
        var hungFinalizeOutcomes: [WatchBackgroundRefreshOutcome] = []
        var lateFinalizeDone: (() -> Void)?
        WatchBackgroundRefreshCoordinator.run(
            deadline: 0.12,
            refreshDeadline: 0.04,
            installExpirationHandler: { _ in },
            clearExpirationHandler: {},
            startRefresh: { _, done in
                done()
            },
            finalize: { done in
                lateFinalizeDone = done
            },
            onComplete: { outcome in
                XCTAssertTrue(Thread.isMainThread)
                hungFinalizeOutcomes.append(outcome)
                hungFinalizeDone.fulfill()
            }
        )
        wait(for: [hungFinalizeDone], timeout: 5.0)
        lateFinalizeDone?()
        XCTAssertEqual(hungFinalizeOutcomes, [.timedOut])

        // Early watchOS expiration during refresh skips finalize, flips isActive to false, and completes once.
        let earlyExpireDone = expectation(description: "Early expiration completes without running finalize")
        var expireHandler: (() -> Void)?
        var expireIsActive: (() -> Bool)?
        var expiredFinalizeCalled = false
        var expiredOutcomes: [WatchBackgroundRefreshOutcome] = []
        WatchBackgroundRefreshCoordinator.run(
            deadline: successPathDeadline,
            refreshDeadline: 15.0,
            installExpirationHandler: { expireHandler = $0 },
            clearExpirationHandler: { expireHandler = nil },
            startRefresh: { isActive, _ in
                expireIsActive = isActive
            },
            finalize: { done in
                expiredFinalizeCalled = true
                done()
            },
            onComplete: { outcome in
                XCTAssertTrue(Thread.isMainThread)
                expiredOutcomes.append(outcome)
                earlyExpireDone.fulfill()
            }
        )
        expireHandler?()
        wait(for: [earlyExpireDone], timeout: 15.0)
        XCTAssertEqual(expireIsActive?(), false)
        XCTAssertFalse(expiredFinalizeCalled)
        XCTAssertEqual(expiredOutcomes, [.expired])
        XCTAssertNil(expireHandler)

        // Duplicate synchronous refresh & finalize completions run finalize once and onComplete once.
        var syncFinalizeCount = 0
        var syncCompleteOutcomes: [WatchBackgroundRefreshOutcome] = []
        WatchBackgroundRefreshCoordinator.run(
            deadline: successPathDeadline,
            refreshDeadline: 15.0,
            installExpirationHandler: { _ in },
            clearExpirationHandler: {},
            startRefresh: { _, done in
                done()
                done()
            },
            finalize: { done in
                syncFinalizeCount += 1
                done()
                done()
            },
            onComplete: { outcome in
                syncCompleteOutcomes.append(outcome)
            }
        )
        XCTAssertEqual(syncFinalizeCount, 1)
        XCTAssertEqual(syncCompleteOutcomes, [.refreshed])
    }

    func testBackgroundRefreshSchedulerDefersOverlappingPushesHandlesOverlappingWakesAndCancelsWaiters() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        struct PendingSubmission {
            let date: Date
            let token: String
            let complete: (Error?) -> Void
        }

        // Case 1: Overlapping idle push during a cold wake must NOT lock in 60 minutes before
        // the printer replies with an active print (42.5%).
        var submissions: [PendingSubmission] = []
        let scheduler = WatchBackgroundRefreshScheduler(
            submitRefresh: { date, userInfo, completion in
                submissions.append(PendingSubmission(date: date, token: userInfo as String, complete: completion))
            },
            nowProvider: { now }
        )

        let cycle1 = scheduler.beginBackgroundRefresh(userInfo: "previous-process-token")
        XCTAssertTrue(scheduler.schedule.hasActiveRefreshCycle)

        // Overlapping idle complication push arrives during Stage 1 -> updates cadence memory but defers submission
        scheduler.schedule(completion: 0)
        XCTAssertTrue(submissions.isEmpty)
        XCTAssertEqual(scheduler.schedule.lastKnownCompletion, 0)

        // Printer replies with active print (42.5%) -> ComplicationController notifies schedule(42.5),
        // then finalize ends cycle1 and submits 15m once
        scheduler.schedule(completion: 42.5)
        XCTAssertTrue(submissions.isEmpty)

        let coldSettled = expectation(description: "Cold wake schedules 15m after deferred idle push")
        let cancelCold = scheduler.ensureScheduled(
            endingRefreshCycleID: cycle1,
            fallbackCompletion: 42.5,
            hasDefaultPrinter: true
        ) {
            coldSettled.fulfill()
        }
        XCTAssertFalse(scheduler.schedule.hasActiveRefreshCycle)
        XCTAssertEqual(submissions.count, 1)
        XCTAssertEqual(submissions[0].date, now.addingTimeInterval(15 * 60))
        XCTAssertEqual(scheduler.pendingWaiterCount, 1)

        submissions[0].complete(nil)
        wait(for: [coldSettled], timeout: 5.0)
        cancelCold() // Idempotent after drain
        XCTAssertEqual(scheduler.pendingWaiterCount, 0)
        XCTAssertTrue(scheduler.schedule.hasAcceptedSchedule(forMinutes: 15, at: now))

        // Older wake arriving while a valid 15m successor is already accepted preserves the 15m successor
        // and completes ensureScheduled synchronously leaving zero waiters behind.
        let olderCycle = scheduler.beginBackgroundRefresh(userInfo: "stale-earlier-token")
        var syncCompleted = false
        let cancelSync = scheduler.ensureScheduled(
            endingRefreshCycleID: olderCycle,
            fallbackCompletion: 0,
            hasDefaultPrinter: true
        ) {
            syncCompleted = true
        }
        XCTAssertTrue(syncCompleted)
        XCTAssertEqual(scheduler.pendingWaiterCount, 0)
        XCTAssertEqual(submissions.count, 1)
        XCTAssertTrue(scheduler.schedule.hasAcceptedSchedule(forMinutes: 15, at: now))
        cancelSync()

        // Case 2: Two overlapping wakes where wake A expires early while wake B is still refreshing.
        // Wake A expiring releases only wake A's cycle ID without locking in 60m; wake B then books 15m.
        var overlapSubmissions: [PendingSubmission] = []
        let overlapScheduler = WatchBackgroundRefreshScheduler(
            submitRefresh: { date, userInfo, completion in
                overlapSubmissions.append(PendingSubmission(date: date, token: userInfo as String, complete: completion))
            },
            nowProvider: { now }
        )

        let wakeA = overlapScheduler.beginBackgroundRefresh(userInfo: nil)
        let wakeB = overlapScheduler.beginBackgroundRefresh(userInfo: nil)
        // Wake A expires early -> removes only wakeA; wakeB still owns the scheduling decision
        overlapScheduler.rearmIfNeeded(endingRefreshCycleID: wakeA, fallbackCompletion: nil, hasDefaultPrinter: true)
        XCTAssertTrue(overlapScheduler.schedule.hasActiveRefreshCycle)
        XCTAssertTrue(overlapSubmissions.isEmpty)

        // Wake B finishes with active print (42.5%) -> ends wakeB and schedules 15m
        let wakeBSettled = expectation(description: "Wake B schedules 15m after wake A expired")
        overlapScheduler.ensureScheduled(
            endingRefreshCycleID: wakeB,
            fallbackCompletion: 42.5,
            hasDefaultPrinter: true
        ) {
            wakeBSettled.fulfill()
        }
        XCTAssertEqual(overlapSubmissions.count, 1)
        XCTAssertEqual(overlapSubmissions[0].date, now.addingTimeInterval(15 * 60))
        overlapSubmissions[0].complete(nil)
        wait(for: [wakeBSettled], timeout: 5.0)
        XCTAssertTrue(overlapScheduler.schedule.hasAcceptedSchedule(forMinutes: 15, at: now))

        // Case 3: Waiter cancellation on timeout/expiration releases only the cancelled waiter (and any
        // captured task object), preserves the single in-flight submission and other waiters, and lets
        // a late WatchKit callback settle cleanly without firing the cancelled waiter.
        var cancelSubmissions: [PendingSubmission] = []
        let cancelScheduler = WatchBackgroundRefreshScheduler(
            submitRefresh: { date, userInfo, completion in
                cancelSubmissions.append(PendingSubmission(date: date, token: userInfo as String, complete: completion))
            },
            nowProvider: { now }
        )

        final class MockBackgroundTask {}
        weak var weakTask: MockBackgroundTask?
        var cancelledWaiterFired = false
        var cancelFirstWaiter: (() -> Void)?

        let waiterCycle = cancelScheduler.beginBackgroundRefresh(userInfo: nil)
        autoreleasepool {
            let task = MockBackgroundTask()
            weakTask = task
            cancelFirstWaiter = cancelScheduler.ensureScheduled(
                endingRefreshCycleID: waiterCycle,
                fallbackCompletion: 42.5,
                hasDefaultPrinter: true
            ) {
                _ = task
                cancelledWaiterFired = true
            }
        }
        XCTAssertNotNil(weakTask)
        XCTAssertEqual(cancelSubmissions.count, 1)
        XCTAssertEqual(cancelScheduler.pendingWaiterCount, 1)

        // A second waiter joins the same in-flight submission
        let secondWaiterDone = expectation(description: "Non-cancelled waiter still receives settlement")
        cancelScheduler.ensureScheduled(
            fallbackCompletion: 42.5,
            hasDefaultPrinter: true
        ) {
            secondWaiterDone.fulfill()
        }
        XCTAssertEqual(cancelScheduler.pendingWaiterCount, 2)
        XCTAssertEqual(cancelSubmissions.count, 1)

        // First task hits hard deadline -> cancels its waiter (idempotently), releasing task immediately
        cancelFirstWaiter?()
        cancelFirstWaiter?()
        cancelFirstWaiter = nil
        XCTAssertNil(weakTask)
        XCTAssertEqual(cancelScheduler.pendingWaiterCount, 1)
        XCTAssertTrue(cancelScheduler.schedule.hasInFlightRequest)

        // Late WatchKit callback arrives after first task completed -> accepts 15m and wakes only second waiter
        cancelSubmissions[0].complete(nil)
        wait(for: [secondWaiterDone], timeout: 5.0)
        XCTAssertFalse(cancelledWaiterFired)
        XCTAssertEqual(cancelScheduler.pendingWaiterCount, 0)
        XCTAssertTrue(cancelScheduler.schedule.hasAcceptedSchedule(forMinutes: 15, at: now))
    }

    func testConnectivityTaskDrainWaitsForActivationAndPendingContentThenDrainsAllWaiters() {
        var drain = WatchConnectivityTaskDrain()
        var completedTasks: [String] = []

        // Cold launch: session is still activating -> task waits
        let result1 = drain.enqueue(status: .activating) {
            completedTasks.append("task-1")
        }
        guard case .queued = result1 else {
            return XCTFail("Expected task-1 to be queued while activating")
        }
        XCTAssertEqual(drain.pendingCount, 1)
        XCTAssertEqual(completedTasks, [])

        // Session activates with pending transfers -> still waits; second task joins queue
        XCTAssertTrue(drain.update(status: .activated(hasContentPending: true)).isEmpty)
        let result2 = drain.enqueue(status: .activated(hasContentPending: true)) {
            completedTasks.append("task-2")
        }
        guard case .queued = result2 else {
            return XCTFail("Expected task-2 to be queued while content is pending")
        }
        XCTAssertEqual(drain.pendingCount, 2)
        XCTAssertEqual(completedTasks, [])

        // Pending transfers finish -> both callbacks are returned and run once after mutation ends
        let drainedCallbacks = drain.update(status: .activated(hasContentPending: false))
        XCTAssertEqual(drainedCallbacks.count, 2)
        XCTAssertEqual(drain.pendingCount, 0)
        for callback in drainedCallbacks {
            callback()
        }
        XCTAssertEqual(completedTasks, ["task-1", "task-2"])
        // Repeated notification is a no-op
        XCTAssertTrue(drain.update(status: .activated(hasContentPending: false)).isEmpty)
        XCTAssertEqual(completedTasks, ["task-1", "task-2"])

        // Already activated with no pending content -> signals immediate completion without mutating callback
        let immediateResult = drain.enqueue(status: .activated(hasContentPending: false)) {
            completedTasks.append("task-3")
        }
        XCTAssertEqual(immediateResult, .completeNow)
        XCTAssertEqual(completedTasks, ["task-1", "task-2"])
    }

    func testConnectivityTaskDrainCompletesOnFailureUnsupportedAndAllowsReEntrantCancelOnDrain() {
        // Activation failure drains queued tasks immediately instead of hanging until deadline
        var failureDrain = WatchConnectivityTaskDrain()
        var completed = 0
        guard case .queued = failureDrain.enqueue(status: .activating, complete: { completed += 1 }) else {
            return XCTFail("Expected task to queue while activating")
        }
        let failureCallbacks = failureDrain.update(status: .activationFailed)
        XCTAssertEqual(failureCallbacks.count, 1)
        failureCallbacks.forEach { $0() }
        XCTAssertEqual(completed, 1)
        XCTAssertEqual(failureDrain.pendingCount, 0)

        // Unsupported device signals immediate completion
        var unsupportedDrain = WatchConnectivityTaskDrain()
        XCTAssertEqual(unsupportedDrain.enqueue(status: .unsupported, complete: {}), .completeNow)

        // Regression: a queued task that drains normally and runs its cancellation closure
        // (calling drain.remove on the owning class property) must NOT trigger Swift's
        // simultaneous-access exclusivity crash.
        final class DrainHolder {
            var drain = WatchConnectivityTaskDrain()
        }
        let holder = DrainHolder()
        let normalDrainExpectation = expectation(description: "Queued connectivity task drains and runs cancelWait cleanly")
        var drainedOutcomes: [WatchBackgroundRefreshOutcome] = []
        var cancelWait: (() -> Void)?

        WatchBackgroundRefreshCoordinator.run(
            deadline: successPathDeadline,
            installExpirationHandler: { _ in },
            clearExpirationHandler: {},
            startRefresh: { _, done in
                var waiterID: UInt64?
                switch holder.drain.enqueue(status: .activated(hasContentPending: true), complete: done) {
                case .completeNow:
                    done()
                case .queued(let id):
                    waiterID = id
                }
                cancelWait = {
                    if let id = waiterID {
                        waiterID = nil
                        holder.drain.remove(id: id)
                    }
                }
            },
            onComplete: { outcome in
                cancelWait?()
                cancelWait = nil
                drainedOutcomes.append(outcome)
                normalDrainExpectation.fulfill()
            }
        )
        let normalCallbacks = holder.drain.update(status: .activated(hasContentPending: false))
        XCTAssertEqual(normalCallbacks.count, 1)
        normalCallbacks.forEach { $0() }
        wait(for: [normalDrainExpectation], timeout: 15.0)
        XCTAssertEqual(drainedOutcomes, [.refreshed])
        XCTAssertEqual(holder.drain.pendingCount, 0)

        // Expiration/deadline via WatchBackgroundRefreshCoordinator removes the waiter and completes once
        let timeoutHolder = DrainHolder()
        let timeoutExpectation = expectation(description: "Stalled connectivity task times out cleanly")
        var outcomes: [WatchBackgroundRefreshOutcome] = []
        var timeoutWaiterID: UInt64?

        WatchBackgroundRefreshCoordinator.run(
            deadline: 0.1,
            installExpirationHandler: { _ in },
            clearExpirationHandler: {},
            startRefresh: { _, done in
                if case .queued(let id) = timeoutHolder.drain.enqueue(status: .activated(hasContentPending: true), complete: done) {
                    timeoutWaiterID = id
                }
            },
            onComplete: { outcome in
                if let id = timeoutWaiterID {
                    timeoutHolder.drain.remove(id: id)
                    timeoutWaiterID = nil
                }
                outcomes.append(outcome)
                timeoutExpectation.fulfill()
            }
        )

        wait(for: [timeoutExpectation], timeout: 5.0)
        XCTAssertEqual(outcomes, [.timedOut])
        XCTAssertEqual(timeoutHolder.drain.pendingCount, 0)
        // Late drain after timeout does not double-complete
        XCTAssertTrue(timeoutHolder.drain.update(status: .activated(hasContentPending: false)).isEmpty)
        XCTAssertEqual(outcomes, [.timedOut])
    }

    func testWatchJobCommandDispatcherAlwaysInvokesCallbackWhenPrinterOrDirectClientUnavailable() {
        let commands = ["pause_job", "resume_job", "cancel_job"]

        for key in commands {
            // Missing default printer -> invokes callback(false, "No printer") without touching WC or HTTP
            var missingPrinterResult: (Bool, String?)?
            var wcCalled = false
            var httpCalled = false
            WatchJobCommandDispatcher.dispatch(
                target: nil as String?,
                printerName: { $0 },
                messageKey: key,
                noPrinterError: "No printer",
                sendViaWatchConnectivity: { _, _, _ in wcCalled = true },
                sendViaDirectHTTP: { _ in
                    httpCalled = true
                    return true
                },
                callback: { requested, error in
                    missingPrinterResult = (requested, error)
                }
            )
            XCTAssertEqual(missingPrinterResult?.0, false)
            XCTAssertEqual(missingPrinterResult?.1, "No printer")
            XCTAssertFalse(wcCalled)
            XCTAssertFalse(httpCalled)

            // WatchConnectivity unavailable + direct HTTP client unavailable -> invokes callback(false, "No printer")
            var noWCResult: (Bool, String?)?
            WatchJobCommandDispatcher.dispatch(
                target: "MK4",
                printerName: { $0 },
                messageKey: key,
                noPrinterError: "No printer",
                sendViaWatchConnectivity: nil,
                sendViaDirectHTTP: { _ in false },
                callback: { requested, error in
                    noWCResult = (requested, error)
                }
            )
            XCTAssertEqual(noWCResult?.0, false)
            XCTAssertEqual(noWCResult?.1, "No printer")

            // WatchConnectivity sendMessage fails + direct HTTP client unavailable -> invokes callback(false, "No printer")
            var failedWCResult: (Bool, String?)?
            var sentPayload: [String: Any]?
            WatchJobCommandDispatcher.dispatch(
                target: "MK4",
                printerName: { $0 },
                messageKey: key,
                noPrinterError: "No printer",
                sendViaWatchConnectivity: { message, _, onError in
                    sentPayload = message
                    onError(NSError(domain: "WCSession", code: 7007, userInfo: nil))
                },
                sendViaDirectHTTP: { _ in false },
                callback: { requested, error in
                    failedWCResult = (requested, error)
                }
            )
            XCTAssertEqual(sentPayload?[key] as? String, "MK4")
            XCTAssertEqual(failedWCResult?.0, false)
            XCTAssertEqual(failedWCResult?.1, "No printer")
        }

        // WatchConnectivity sendMessage fails after default printer switches mid-flight ->
        // direct HTTP fallback must target the original printer snapshot, never the newly selected one.
        struct PrinterSnapshot: Equatable {
            let name: String
            let url: String
        }
        let printerA = PrinterSnapshot(name: "Printer A", url: "http://printer-a.local")
        let printerB = PrinterSnapshot(name: "Printer B", url: "http://printer-b.local")
        var currentDefault = printerA
        var triggerWCError: ((Error) -> Void)?
        var fallbackTarget: PrinterSnapshot?

        WatchJobCommandDispatcher.dispatch(
            target: currentDefault,
            printerName: { $0.name },
            messageKey: "cancel_job",
            noPrinterError: "No printer",
            sendViaWatchConnectivity: { _, _, onError in
                triggerWCError = onError
            },
            sendViaDirectHTTP: { target in
                fallbackTarget = target
                return true
            },
            callback: { _, _ in
                XCTFail("Dispatcher should let configured direct HTTP client invoke callback")
            }
        )
        // Simulate mid-flight default printer switch while sendMessage is awaiting reply
        currentDefault = printerB
        triggerWCError?(NSError(domain: "WCSession", code: 7007, userInfo: nil))
        XCTAssertEqual(fallbackTarget, printerA)
        XCTAssertNotEqual(fallbackTarget, currentDefault)

        // WatchConnectivity replies with explicit error -> reports error without direct HTTP fallback
        var wcErrorResult: (Bool, String?)?
        var httpCalledOnWCError = false
        WatchJobCommandDispatcher.dispatch(
            target: "MK4",
            printerName: { $0 },
            messageKey: "cancel_job",
            noPrinterError: "No printer",
            sendViaWatchConnectivity: { _, replyHandler, _ in
                replyHandler(["error": "Ambiguous printer"])
            },
            sendViaDirectHTTP: { _ in
                httpCalledOnWCError = true
                return true
            },
            callback: { requested, error in
                wcErrorResult = (requested, error)
            }
        )
        XCTAssertEqual(wcErrorResult?.0, false)
        XCTAssertEqual(wcErrorResult?.1, "Ambiguous printer")
        XCTAssertFalse(httpCalledOnWCError)

        // WatchConnectivity succeeds -> reports success
        var wcSuccessResult: (Bool, String?)?
        WatchJobCommandDispatcher.dispatch(
            target: "MK4",
            printerName: { $0 },
            messageKey: "resume_job",
            noPrinterError: "No printer",
            sendViaWatchConnectivity: { _, replyHandler, _ in
                replyHandler(["": ""])
            },
            sendViaDirectHTTP: { _ in
                XCTFail("Direct HTTP should not run after WC success")
                return false
            },
            callback: { requested, error in
                wcSuccessResult = (requested, error)
            }
        )
        XCTAssertEqual(wcSuccessResult?.0, true)
        XCTAssertNil(wcSuccessResult?.1)
    }

    private func printer(name: String, position: Int16?, isDefault: Bool) -> [String: Any] {
        var printer: [String: Any] = ["name": name, "isDefault": isDefault]
        if let position = position {
            printer["position"] = position
        }
        return printer
    }

    private func printingPayload(printer: String, completion: Double, secondsLeft: Int) -> [String: Any] {
        [
            "printer": printer,
            "state": "Printing",
            "completion": completion,
            "printTimeLeft": secondsLeft,
            "bedTemp": 60.0,
            "tool0Temp": 210.5
        ]
    }
}
