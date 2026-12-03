import XCTest

final class FlowUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    private func launch(_ flags: [String] = [], _ language: String = "en", _ locale: String = "en_US", reset: Bool = true) {
        app.terminate()
        app.launchArguments = ["-seed", "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
            + (reset ? ["-reset"] : []) + flags
        app.launchEnvironment["STITCH_STYLE_CODE"] = "ST1:" + Data("1,navy,4,5".utf8).base64EncodedString()
        app.launch()
    }

    private func button(_ id: String) -> XCUIElement { app.buttons.matching(identifier: id).firstMatch }

    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = button(id)
        XCTAssertTrue(element.waitForExistence(timeout: 16), id, file: file, line: line)
        for _ in 0..<5 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, id, file: file, line: line)
        element.tap()
    }

    private func find(_ id: String, timeout: TimeInterval = 15) -> XCUIElement {
        let element = app.descendants(matching: .any).matching(identifier: id).firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), id)
        return element
    }

    private func stitch() {
        XCTAssertTrue(find("home.selected").label.contains("4"))
        tap("home.stitch")
        _ = find("result.dimensions", timeout: 50)
    }

    private func adjust(_ index: Int, change: Bool = false) {
        tap("seam.jump.\(index)")
        if change {
            let before = find("seam.offset").label
            tap("seam.plus")
            XCTAssertNotEqual(find("seam.offset").label, before)
        }
        tap("seam.done")
    }

    private func reviewSeams(adjustSecond: Bool = false) {
        for i in [2, 1, 3] where !button("result.save").isEnabled { adjust(i, change: adjustSecond && i == 2) }
        XCTAssertTrue(button("result.save").isEnabled)
    }

    private func mask() {
        tap("result.mosaic")
        let canvas = find("mosaic.canvas")
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.033, dy: 0.008))
        let end = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.53, dy: 0.067))
        start.press(forDuration: 0.12, thenDragTo: end)
        tap("mosaic.add")
        tap("mosaic.close")
    }

    func testFirstWallSeamsPhotosMaskAndStyleCode() {
        launch(["-store-shots"])
        tap("paywall.close")
        stitch()
        XCTAssertFalse(button("result.save").isEnabled)
        reviewSeams(adjustSecond: true)
        tap("result.save")
        XCTAssertTrue(find("status.notice", timeout: 30).label.contains("Photos"), find("status.notice").label)
        tap("status.close")
        mask()
        tap("result.save")
        tap("delivery.confirm")
        _ = find("status.notice", timeout: 30)
        tap("status.close")
        tap("result.mosaic")
        _ = find("paywall.title")
        tap("paywall.continue")
        tap("result.back")
        tap("home.settings")
        tap("settings.code")
        tap("code.paste")
        tap("code.preview")
        _ = find("style.preview")
        tap("code.apply")
        XCTAssertFalse(app.alerts.firstMatch.exists)

        launch(reset: false)
        _ = find("home.title")
        XCTAssertFalse(button("paywall.close").exists)
        tap("home.draft")
        _ = find("result.dimensions", timeout: 30)
    }

    func testSkipFirstPaywall() {
        launch(["-skip-first-paywall"])
        _ = find("home.selected")
        XCTAssertFalse(button("paywall.close").exists)
    }

    func testGridFreeLimitAndSave() {
        launch(["-skip-first-paywall"])
        tap("home.grid")
        for index in 1...12 { tap("grid.picker.photo.\(index)") }
        tap("grid.picker.done")
        let limit = find("grid.paywall.limit")
        XCTAssertTrue(limit.label.contains("9") && limit.label.contains("100"))
        tap("paywall.close")

        let dimensions = find("result.dimensions", timeout: 30)
        XCTAssertTrue(dimensions.label.hasPrefix("9 photos"))
        XCTAssertTrue(find("grid.columns.value").label.contains("3"))
        XCTAssertFalse(button("grid.columns.less").isEnabled)
        tap("grid.columns.more")
        XCTAssertTrue(find("grid.columns.value").label.contains("4"))
        tap("grid.spacing.6")
        tap("result.save")
        XCTAssertTrue(find("status.notice", timeout: 30).label.contains("Photos"), find("status.notice").label)
        tap("result.back")
        _ = find("home.draft")
        let history = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "history.")).firstMatch
        XCTAssertTrue(history.waitForExistence(timeout: 15))
        XCTAssertTrue(history.label.contains("9"))
    }

    func testRecordingStitchesAndSavesHEIC() {
        launch(["-skip-first-paywall", "-seed-recording"])
        tap("home.recording")
        tap("recording.picker.sample")
        _ = find("result.dimensions", timeout: 60)
        XCTAssertTrue(find("status.notice").label.contains("Recording stitched"))
        tap("status.close")
        confirmRecordingSeams()
        tap("result.style")
        tap("style.format.heic")
        tap("style.close")
        tap("result.save")
        XCTAssertTrue(find("status.notice", timeout: 35).label.contains("Photos"))
    }

    func testRecordingGapOpensOriginalFrames() throws {
        launch(["-skip-first-paywall", "-seed-recording", "-seed-recording-gap"])
        tap("home.recording")
        tap("recording.picker.sample")
        let dimensions = app.descendants(matching: .any).matching(identifier: "result.dimensions").firstMatch
        let trim = button("recording.limit.trim")
        for _ in 0..<60 where !dimensions.exists && !trim.exists { Thread.sleep(forTimeInterval: 1) }
        if trim.exists { tap("recording.limit.trim") }
        _ = find("result.dimensions", timeout: 50)
        tap("status.close")
        XCTAssertFalse(button("result.save").isEnabled)
        let repick = button("recording.repick.close")
        for index in 1..<5 where button("seam.jump.\(index)").exists {
            tap("seam.jump.\(index)")
            if repick.waitForExistence(timeout: 2) { break }
            tap("seam.done")
        }
        XCTAssertTrue(repick.exists)
        _ = find("recording.frame.0", timeout: 25)
        let frames = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "recording.frame."))
        let replacement = try XCTUnwrap(frames.allElementsBoundByIndex.first { $0.isEnabled && $0.isHittable })
        let chosenTime = replacement.label
        replacement.tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: repick)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 20), .completed)
        XCTAssertTrue(button("recording.repick").waitForExistence(timeout: 20))
        tap("recording.repick")
        let current = frames.matching(NSPredicate(format: "label BEGINSWITH %@", chosenTime)).firstMatch
        XCTAssertTrue(current.waitForExistence(timeout: 25))
        XCTAssertFalse(current.isEnabled)
    }

    private func confirmRecordingSeams() {
        for index in 1..<5 where !button("result.save").isEnabled && button("seam.jump.\(index)").exists {
            tap("seam.jump.\(index)")
            if button("recording.repick.close").waitForExistence(timeout: 2) { tap("recording.repick.close") }
            tap("seam.done")
        }
        XCTAssertTrue(button("result.save").isEnabled)
    }

    func testCropSingleScreenshot() {
        launch(["-skip-first-paywall"])
        stitch()
        let before = find("result.dimensions").label
        tap("slice.crop.0")
        let handle = find("crop.top")
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 4)))
        shot("paid-03-crop")
        tap("crop.done")
        let after = find("result.dimensions")
        let predicate = NSPredicate(format: "label != %@", before)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: predicate, evaluatedWith: after)], timeout: 10), .completed)
    }

    func testStoreScreenshotsEnglish() { store("en", "en_US") }
    func testStoreScreenshotsSimplified() { store("zh-Hans", "zh_CN") }
    func testStoreScreenshotsTraditional() { store("zh-Hant", "zh_TW") }
    func testStoreScreenshotsJapanese() { store("ja", "ja_JP") }

    private func store(_ language: String, _ locale: String) {
        let prefix = "store-\(language)-"
        launch(["-store-shots"], language, locale)
        _ = find("paywall.title")
        XCTAssertTrue(button("paywall.buy").isEnabled)
        shot(prefix + "05-paywall")
        if language == "en" { shot("paid-01-paywall") }
        tap("paywall.continue")
        _ = find("home.selected")
        shot(prefix + "01-home")
        stitch()
        reviewSeams()
        tap("result.top")
        let save = button("result.save")
        let share = button("result.share")
        XCTAssertTrue(save.isEnabled && save.isHittable)
        XCTAssertTrue(share.isEnabled && share.isHittable)
        shot(prefix + "02-result")
        tap("seam.jump.1")
        _ = find("seam.editing")
        XCTAssertTrue(save.isEnabled && save.isHittable)
        XCTAssertTrue(share.isEnabled && share.isHittable)
        shot(prefix + "03-seam")
        tap("seam.done")
        tap("result.top")
        mask()
        shot(prefix + "04-mosaic")
    }

    private func shot(_ name: String) {
        let item = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }
}
