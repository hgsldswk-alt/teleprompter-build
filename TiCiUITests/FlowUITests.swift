import XCTest

final class FlowUITests: XCTestCase {
    private let app = XCUIApplication()
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(_ extra: [String] = [], reset: Bool = true, firstOffer: Bool = false) {
        let skipOffer = extra.contains("-first-paywall") ? [] : ["-skip-first-paywall"]
        app.launchArguments = ["-ui-testing", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + (reset ? ["-reset"] : []) + skipOffer + extra
        app.launch()
        let openingElement: String
        if firstOffer { openingElement = "continueFree" }
        else if extra.contains("-rhythm") { openingElement = "closeRhythm" }
        else if extra.contains("-clip-tools") { openingElement = "closeClipTools" }
        else if extra.contains("-audio-fixture") { openingElement = "closeAudio" }
        else if extra.contains("-work-import") { openingElement = "addImportedWork" }
        else if extra.contains("-savesheet") { openingElement = "closeSaveSheet" }
        else if extra.contains("-camera") || extra.contains("-legacy-quota") { openingElement = "closePrompter" }
        else { openingElement = "newScript" }
        XCTAssertTrue(app.buttons[openingElement].waitForExistence(timeout: 15))
    }
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }
    private func tap(_ identifier: String) {
        let button = app.buttons[identifier]
        XCTAssertTrue(button.waitForExistence(timeout: 8), identifier)
        button.tap()
    }
    private func previewButton(_ identifier: String) -> XCUIElement {
        let matches = app.buttons.matching(identifier: identifier)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            matches.count == 1 && matches.element.isHittable
        }, object: nil)
        let result = XCTWaiter.wait(for: [ready], timeout: 8)
        if result != .completed {
            let buttons = matches.allElementsBoundByIndex
            let hittable = buttons.filter { $0.isHittable }.count
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "\(identifier) accessibility hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            XCTAssertEqual(result, .completed, "\(identifier): expected one tappable button, found \(buttons.count) (\(hittable) tappable)")
        }
        return matches.element
    }
    private func shot(_ name: String) throws {
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let directory = ProcessInfo.processInfo.environment["TEST_RUNNER_SHOTS_DIR"] {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try? screenshot.pngRepresentation.write(to: url.appendingPathComponent(name + ".png"))
        }
    }
    private func type(_ text: String, into element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        for _ in 0..<4 {
            element.tap()
            let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: element)
            if XCTWaiter.wait(for: [focused], timeout: 2) == .completed { break }
        }
        element.typeText(text)
    }
    private func firstScript() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "script-")).element(boundBy: 0)
    }

    func testCreatePromptAdjustMirrorDeleteUndoAndPaywall() throws {
        launch(["-paid-mode"])
        XCTAssertTrue(firstScript().waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "script-", "Basic teleprompter sample")).firstMatch.exists)  // 11-30 去试用后示例稿改名
        try shot("01-first-launch")
        tap("newScript")
        let title = app.textFields["scriptTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        type("Camera practice", into: title)
        let body = app.textViews["scriptBody"]
        type("Hello camera. Take a breath and speak naturally.\nThis is the second paragraph.\nKeep a steady pace and pause when you need to.", into: body)
        try shot("02-editor")
        tap("saveScript")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "script-", "Camera practice")).firstMatch.waitForExistence(timeout: 5))
        let countAppears = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "23 words"), object: firstScript())
        XCTAssertEqual(XCTWaiter.wait(for: [countAppears], timeout: 8), .completed)
        try shot("03-created-script")
        firstScript().tap()
        XCTAssertTrue(app.buttons["startScroll"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.alerts.count, 0)
        tap("scroll-constant")
        tap("openAppearance")
        let size = app.sliders["fontSize"]
        XCTAssertTrue(size.waitForExistence(timeout: 5))
        size.adjust(toNormalizedSliderPosition: 0.6)
        let mirror = app.switches["mirrorHorizontal"]
        for _ in 0..<4 where !mirror.isHittable { app.swipeUp() }
        XCTAssertTrue(mirror.isHittable)
        XCTAssertEqual(mirror.value as? String, "0")
        flip(mirror)
        let confirm = previewButton("appearance-premium-preview-mirror-confirm")
        previewButton("appearance-premium-preview-mirror-cancel").tap()
        let confirmationDismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: confirm)
        XCTAssertEqual(XCTWaiter.wait(for: [confirmationDismissed], timeout: 5), .completed)
        XCTAssertEqual(mirror.value as? String, "0")
        flip(mirror)
        previewButton("appearance-premium-preview-mirror-confirm").tap()
        let mirrorEnabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: mirror)
        XCTAssertEqual(XCTWaiter.wait(for: [mirrorEnabled], timeout: 5), .completed)
        let countdown = app.switches["countdownToggle"]
        if countdown.value as? String == "1" { countdown.tap() }
        try shot("04-appearance-mirror")
        tap("closeAppearance")
        tap("startScroll")
        let paused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "Pause"), object: app.buttons["startScroll"])
        XCTAssertEqual(XCTWaiter.wait(for: [paused], timeout: 8), .completed)
        try shot("05-constant-scrolling")
        tap("startScroll")
        tap("closePrompter")
        XCTAssertTrue(app.buttons["newScript"].waitForExistence(timeout: 5))
        let script = firstScript()
        let deleteButton = "delete-" + script.identifier
        script.swipeLeft()
        tap(deleteButton)
        XCTAssertTrue(app.buttons["undoDelete"].waitForExistence(timeout: 5))
        try shot("06-deleted")
        tap("undoDelete")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "script-", "Camera practice")).firstMatch.waitForExistence(timeout: 5))
        try shot("07-undo")
        app.terminate()
        launch(["-paid-mode"], reset: false)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "script-", "Camera practice")).firstMatch.exists)
        tap("openSettings")
        tap("openPaywall")
        XCTAssertTrue(app.buttons["buyPro"].waitForExistence(timeout: 5))
        try shot("08-paywall")
        tap("closePaywall")
        tap("closeSettings")
    }

    func testFirstOpenOfferDismissesAndDoesNotReturn() throws {
        launch(["-first-paywall"], firstOffer: true)
        XCTAssertTrue(app.staticTexts["Unlock Premium"].exists)
        XCTAssertTrue(app.buttons["buyPro"].exists)
        XCTAssertTrue(app.staticTexts["Unlimited"].exists)
        XCTAssertTrue(app.staticTexts["Standard · Watermark"].exists)
        XCTAssertTrue(app.staticTexts["oneCleanRecording"].exists)
        XCTAssertFalse(app.buttons["newScript"].exists)
        try shot("17-first-open-offer")
        tap("continueFree")
        XCTAssertTrue(app.buttons["newScript"].waitForExistence(timeout: 8))
        XCTAssertTrue(firstScript().label.contains("Basic teleprompter sample"))
        tap("tryVoiceFollow")
        previewButton("prompter-premium-preview-voice-cancel").tap()
        tap("closePrompter")
        XCTAssertTrue(app.buttons["tryVoiceFollow"].waitForExistence(timeout: 5))
        app.terminate()
        launch(["-first-paywall"], reset: false)
        XCTAssertFalse(app.buttons["continueFree"].exists)
        firstScript().tap()
        XCTAssertTrue(app.buttons["scroll-constant"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["trialBadge"].exists)
    }

    func testExistingAndPurchasedInstallsSkipFirstOffer() {
        launch()
        app.terminate()
        launch(["-first-paywall"], reset: false)
        XCTAssertFalse(app.buttons["continueFree"].exists)
        app.terminate()
        launch(["-first-paywall", "-pro"])
        XCTAssertFalse(app.buttons["continueFree"].exists)
    }

    func testFreeLibraryAboveFormerLimitCanGrow() {
        launch(["-full-library"])
        tap("newScript")
        type("Beyond the former limit", into: app.textFields["scriptTitle"])
        type("A new script is saved without purchase.", into: app.textViews["scriptBody"])
        tap("saveScript")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "script-", "Beyond the former limit")).firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["buyPro"].exists)
    }

    func testInjectedScriptCodeImportAndPersistence() throws {
        launch(["-import-code", Self.importCode])
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "script-", "Imported script")).firstMatch.waitForExistence(timeout: 5))
        try shot("09-imported-code")
        app.terminate()
        launch(reset: false)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "script-", "Imported script")).firstMatch.waitForExistence(timeout: 5))
        try shot("10-import-persisted")
    }

    func testCameraSimulatorGracefullyDegradesAndRemoteTest() throws {
        launch(["-demo", "-camera", "-pro"])
        XCTAssertTrue(app.buttons["recordButton"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["recordButton"].isEnabled)
        try shot("11-camera-placeholder")
        tap("closePrompter")
        tap("openSettings")
        tap("testRemote")
        XCTAssertTrue(app.staticTexts["lastRemoteKey"].waitForExistence(timeout: 5))
        try shot("12-remote-test")
        tap("closeRemoteTest")
    }

    func testStatisticsPreviewIsIndependentAndPersistsAcrossLaunches() throws {
        launch(["-paid-mode"])
        tap("openSettings")
        tap("openStatistics")
        let cancel = previewButton("settings-premium-preview-statistics-cancel")
        cancel.tap()
        let cancelled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: cancel)
        XCTAssertEqual(XCTWaiter.wait(for: [cancelled], timeout: 5), .completed)
        XCTAssertFalse(app.staticTexts["valueCounter"].exists)
        tap("openStatistics")
        previewButton("settings-premium-preview-statistics-confirm").tap()
        XCTAssertTrue(app.staticTexts["valueCounter"].waitForExistence(timeout: 5))
        try shot("14-settings-statistics")
        app.terminate()
        launch(["-paid-mode"], reset: false)
        tap("openSettings")
        tap("openStatistics")
        XCTAssertTrue(app.buttons["buyPro"].waitForExistence(timeout: 5))
        tap("closePaywall")
        tap("closeSettings")
        firstScript().tap()
        tap("scroll-voice")
        _ = previewButton("prompter-premium-preview-voice-confirm")
    }

    func testSaveSheetFreeExitAndLegacyAllowance() throws {
        launch(["-paid-mode", "-savesheet"])
        XCTAssertTrue(app.buttons["saveWatermarked"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["buyAndSave"].exists)
        XCTAssertTrue(app.images["savePreview"].waitForExistence(timeout: 5))
        try shot("15-save-sheet")
        tap("buyAndSave")
        XCTAssertTrue(app.buttons["buyPro"].waitForExistence(timeout: 5))
        tap("closePaywall")
        tap("closeSaveSheet")
        XCTAssertTrue(app.buttons["closePrompter"].waitForExistence(timeout: 5))
        app.terminate()
        launch(["-paid-mode", "-legacy-quota"])
        XCTAssertTrue(app.staticTexts["trialBadge"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["trialBadge"].label.contains("2"))
        try shot("16-legacy-quota")
    }

    func testConsecutiveTakesShareOnlyAfterTheCurrentTakeIsSaved() {
        launch(["-camera", "-pro", "-recording-fixture"])
        let share = app.buttons["shareSavedVideo"]
        let record = app.buttons["recordButton"]
        for take in ["A", "B"] {
            startFixtureRecording()
            let readyToStop = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                record.exists && record.label == "Stop recording" && record.isEnabled && record.isHittable
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [readyToStop], timeout: 8), .completed,
                           "\(take) 未进入可停止的录制状态：\(app.debugDescription)")
            XCTAssertTrue(app.staticTexts["readingCompleted"].waitForExistence(timeout: 15),
                          "\(take) 没读完：\(app.debugDescription)")
            XCTAssertFalse(app.buttons["Share video"].exists, take)
            XCTAssertFalse(share.exists, take)
            record.tap()
            XCTAssertTrue(app.buttons["saveClean"].waitForExistence(timeout: 12),
                          "\(take) 未出现保存面板：\(app.debugDescription)")
            XCTAssertFalse(share.exists, take)
            tap("saveClean")
            XCTAssertTrue(share.waitForExistence(timeout: 12), take)
            XCTAssertTrue(share.isEnabled, take)
            tap("closeSaveSheet")
        }
    }

    func testMicrophoneRequiresExplicitSilenceAndLowDiskKeepsPlayableTake() {
        let flags = ["-paid-mode", "-recording-fixture", "-fixture-mic-unavailable", "-fixture-low-export-space"]
        launch(flags + ["-camera"])
        startFixtureRecording(watermark: true)
        let silent = app.alerts.buttons["Record without sound"]
        XCTAssertTrue(silent.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["countdown"].exists)
        XCTAssertFalse(app.buttons["pauseScroll"].exists)
        app.alerts.buttons["Cancel"].tap()
        startFixtureRecording(watermark: true)
        XCTAssertTrue(silent.waitForExistence(timeout: 5))
        silent.tap()
        XCTAssertTrue(app.buttons["pauseScroll"].waitForExistence(timeout: 8))
        tap("recordButton")
        XCTAssertTrue(app.buttons["saveWatermarked"].waitForExistence(timeout: 12))
        tap("saveWatermarked")
        let shortfall = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "more space is needed")).firstMatch
        XCTAssertTrue(shortfall.waitForExistence(timeout: 12))

        app.terminate()
        launch(flags, reset: false)
        tap("pendingBanner")
        let play = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "playPending-")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 8))
        let id = String(play.identifier.dropFirst("playPending-".count))
        XCTAssertTrue(app.staticTexts["pendingDuration-" + id].exists)
        XCTAssertTrue(app.descendants(matching: .any)["pendingDate-" + id].firstMatch.exists)
        XCTAssertTrue(app.buttons["retrySave-" + id].exists)
        play.tap()
        XCTAssertTrue(app.navigationBars["Play video"].waitForExistence(timeout: 8))
    }

    func testReadingRhythmAndParagraphJump() throws {
        launch(["-rhythm", "-pro"])
        XCTAssertTrue(app.descendants(matching: .any)["targetDuration"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["pageMode"].firstMatch.exists)
        tap("closeRhythm")
        let progress = app.staticTexts["readingProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 8))
        XCTAssertEqual(progress.label, "0%")
        tap("nextParagraph")
        XCTAssertNotEqual(progress.label, "0%")
        XCTAssertTrue(app.staticTexts["readingRemaining"].exists)
        tap("jumpParagraph")
        tap("paragraph-0")
        XCTAssertEqual(progress.label, "0%")
        try shot("18-reading-progress")
    }

    func testBuildTemplateAndShareThroughSystemSheet() throws {
        launch(["-pro"])
        tap("openDIY")
        tap("createWork")
        type("Camera introduction", into: app.textFields["workName"])
        tap("Insert Sample Placeholders")
        tap("saveWork")
        let share = app.buttons["shareWork"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 8))
        try shot("19-diy-template")
        share.tap()
        XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: 8) ||
                      app.buttons["AirDrop"].waitForExistence(timeout: 5) ||
                      app.collectionViews.firstMatch.waitForExistence(timeout: 5))
    }

    func testFreeWorkImportAddsASecondCopy() throws {
        launch(["-work-import"])
        try shot("20-diy-import")
        tap("addImportedWork")
        XCTAssertTrue(app.buttons["useWork"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(app.buttons.matching(identifier: "useWork").count, 2)
        XCTAssertFalse(app.buttons["buyPro"].exists)
    }

    func testPauseResumeRecordingAndOpenClipTools() throws {
        launch(["-camera", "-pro", "-recording-fixture"])
        startFixtureRecording()
        tap("pauseRecording")
        XCTAssertTrue(app.staticTexts["recordingStatus"].label.contains("Paused"))
        tap("pauseRecording")
        XCTAssertFalse(app.staticTexts["recordingStatus"].label.contains("Paused"))
        tap("recordButton")
        XCTAssertTrue(app.buttons["saveClean"].waitForExistence(timeout: 12))
        let tools = app.buttons["openClipTools"]
        for _ in 0..<3 where !tools.isHittable { app.swipeUp() }
        tap("openClipTools")
        XCTAssertTrue(app.sliders["trimStart"].waitForExistence(timeout: 8))
        try shot("21-clip-edit")
    }

    func testLocalSubtitleFixtureAndIndependentAudioExport() throws {
        launch(["-clip-tools"])
        let generate = app.buttons["generateCaptions"]
        for _ in 0..<3 where !generate.isHittable { app.swipeUp() }
        tap("generateCaptions")
        XCTAssertTrue(app.buttons["exportSRT"].waitForExistence(timeout: 8))
        try shot("22-local-captions")
        app.terminate()
        launch(["-audio-fixture"])
        tap("startAudio")
        tap("stopAudio")
        XCTAssertTrue(app.buttons["shareAudio"].waitForExistence(timeout: 8))
        try shot("23-independent-audio")
    }

    func testContactAndNewerWorkMessage() throws {
        launch()
        tap("openSettings")
        for _ in 0..<4 where !app.buttons["contactUs"].isHittable { app.swipeUp() }
        let contact = app.buttons["contactUs"]
        XCTAssertTrue(contact.isHittable)
        XCTAssertTrue(contact.label.contains("Contact Us"))
        try shot("24-contact")
        app.terminate()
        launch(["-work-newer"])
        XCTAssertTrue(app.alerts.staticTexts["Update Teleprompter to import this work."].waitForExistence(timeout: 8))
    }

    private func startFixtureRecording(watermark: Bool = false) {
        let record = app.buttons["recordButton"]
        XCTAssertTrue(record.waitForExistence(timeout: 8))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: record)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        record.tap()
        if watermark { tap("Record with watermark") }
        tap("confirmRecordingSpace")
    }

    private static let importCode = "#提词器稿件#eJw9yjEOwjAMBdCrfHmuKrFmY2RmZTGJEVHT2HLdoghxdyaY33vTQek0UdRoQokuq6mHFGzZqwVNdNcyKNEZ25P9D6i_-HBdwTi41YKsReZbv5rwgs6xO7c2wL1gETEM3R366jDOMtPnC9H-LF4#"
}
