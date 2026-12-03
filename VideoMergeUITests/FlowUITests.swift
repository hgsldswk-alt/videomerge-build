import XCTest

final class FlowUITests: XCTestCase {
    private let app = XCUIApplication()
    private let locales = ["en": "en_US", "zh-Hans": "zh_CN", "zh-Hant": "zh_TW", "ja": "ja_JP"]

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    func testPickReorderTrimMergeSaveAndHistory() {
        launch()
        pickThree()
        let first = app.buttons["clip.0"].firstMatch
        let second = app.buttons["clip.1"].firstMatch
        XCTAssertEqual(first.label, "Coastal Road")
        XCTAssertEqual(second.label, "Ocean Waves")
        tap("clip.actions.0")
        let moveLater = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "clip.down.0", "Move Later"
        )).firstMatch
        XCTAssertTrue(moveLater.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(moveLater.isHittable, app.debugDescription)
        moveLater.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Ocean Waves"), object: first
        )], timeout: 10), .completed, app.debugDescription)
        XCTAssertEqual(second.label, "Coastal Road")
        tap("clip.1")
        let trim = app.descendants(matching: .any)["trim.start"].firstMatch
        XCTAssertTrue(trim.waitForExistence(timeout: 12))
        let range = label("trim.range")
        let before = range.label
        let destination = trim.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        destination.press(forDuration: 0.12,
                          thenDragTo: destination.withOffset(CGVector(dx: 200, dy: 0)))
        XCTAssertNotEqual(range.label, before)
        tap("ratio.V")
        tap("editor.merge")
        let duration = label("result.duration", timeout: 140).label
        XCTAssertTrue(duration.hasPrefix("00:"))
        XCTAssertNotEqual(duration, "00:15")
        let bytes = label("result.size").label
        XCTAssertTrue(bytes.contains("MB"))
        XCTAssertGreaterThan(Double(bytes.split(separator: " ").first ?? "0") ?? 0, 0)
        let dimensions = label("result.resolution").label
        XCTAssertEqual(dimensions, "1080 × 1920")
        tap("result.save")
        let saved = app.buttons["result.save"].firstMatch
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Saved to Photos"), object: saved
        )], timeout: 30), .completed)
        tap("navigation.back")
        XCTAssertTrue(app.buttons["home.recent.0"].firstMatch.waitForExistence(timeout: 15))
        tap("home.recent.0")
        XCTAssertTrue(label("result.duration").exists)
    }

    func testCodePreviewAndCancelPreservesDraft() {
        launch(code: "MERGE1:V,FADE,BLUR")
        tap("home.code")
        let text = label("code.preview.details").label
        XCTAssertTrue(text.contains("9:16"))
        XCTAssertTrue(text.contains("Crossfade"))
        XCTAssertTrue(text.contains("Blurred Edges"))
        tap("code.apply")
        pickThree()
        tap("editor.merge")
        tap("work.cancel")
        let merge = app.buttons["editor.merge"].firstMatch
        XCTAssertTrue(merge.waitForExistence(timeout: 30))
        assertThirdClipVisible()
        XCTAssertTrue(merge.isEnabled)
        XCTAssertFalse(app.staticTexts["result.size"].firstMatch.exists)
        tap("navigation.back")
        XCTAssertTrue(app.buttons["home.pick"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["home.recent.0"].firstMatch.exists)
    }

    func testStoreScreenshots() {
        let prefixes = ["en": "Video Merge", "zh-Hans": "视频合并", "zh-Hant": "影片合併", "ja": "動画結合"]
        for language in ["en", "zh-Hans", "zh-Hant", "ja"] {
            launch(language, code: "MERGE1:V,FADE,BLUR")
            let prefix = "store-" + language
            XCTAssertTrue(app.buttons["home.pick"].firstMatch.waitForExistence(timeout: 20))
            shot(prefix + "-01-home")
            pickThree()
            tap("clip.1")
            shot(prefix + "-02-editor")
            tap("editor.transition")
            tap("transition.1.FADE")
            shot(prefix + "-03-transitions")
            tap("panel.transitions.back")
            tap("editor.merge")
            _ = label("result.size", timeout: 140)
            let filename = label("result.name").label
            let base = NSRegularExpression.escapedPattern(for: prefixes[language, default: "Video Merge"])
            XCTAssertNotNil(filename.range(of: "^\(base) [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}\\.[0-9]{2}\\.[0-9]{2}\\.mp4$",
                                           options: .regularExpression), filename)
            shot(prefix + "-04-result")
            tap("navigation.back")
            tap("home.code")
            _ = label("code.preview.details")
            shot(prefix + "-05-code")
        }
    }

    func testMixedPhotoAndVideoExportsOneMovie() {
        launch()
        tap("home.pick")
        tap("seed.photo")
        tap("seed.clip.1")
        tap("seed.add")
        waitUntilMergeReady()
        XCTAssertEqual(app.buttons["clip.0"].firstMatch.label, "Coastal Photo")
        XCTAssertEqual(app.buttons["clip.1"].firstMatch.label, "Ocean Waves")
        let duration = label("photo.duration.value")
        XCTAssertEqual(duration.label, "00:03")
        let slider = app.sliders["photo.duration"]
        for _ in 0..<4 where !slider.isHittable { app.swipeUp() }
        XCTAssertTrue(slider.isHittable)
        slider.adjust(toNormalizedSliderPosition: 0.77)
        XCTAssertNotEqual(duration.label, "00:03")
        tap("editor.merge")
        XCTAssertTrue(label("result.name", timeout: 140).label.hasSuffix(".mp4"))
        XCTAssertTrue(label("result.size").label.contains("MB"))
    }

    func testProjectsRestoreTwoTimelinesAndIndependentEditsAfterRelaunch() {
        launch()
        pickThree()
        tap("ratio.S")
        tap("canvas.cover")
        tap("navigation.back")
        tap("home.pick")
        tap("seed.clip.2")
        tap("seed.add")
        let second = app.buttons["clip.0"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 50))
        XCTAssertTrue(label("trim.range", timeout: 45).exists)
        let secondName = second.label
        tap("ratio.V")
        tap("canvas.fit")
        tap("navigation.back")
        launch(reset: false)
        tap("home.projects")
        tap("draft.open.0")
        XCTAssertEqual(app.buttons["clip.0"].firstMatch.label, secondName)
        XCTAssertFalse(app.buttons["clip.1"].firstMatch.exists)
        XCTAssertTrue(app.buttons["ratio.V"].firstMatch.isSelected)
        XCTAssertTrue(app.buttons["canvas.fit"].firstMatch.isSelected)
        tap("navigation.back")
        tap("home.projects")
        tap("draft.open.1")
        XCTAssertEqual(app.buttons["clip.0"].firstMatch.label, "Coastal Road")
        assertThirdClipVisible()
        XCTAssertTrue(app.buttons["ratio.S"].firstMatch.isSelected)
        XCTAssertTrue(app.buttons["canvas.cover"].firstMatch.isSelected)
    }

    func testCameraCaptureImportsAndAppendsRecordedClips() {
        launch(cameraFixture: true)
        tap("home.camera")
        let first = app.buttons["clip.0"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 45))
        XCTAssertTrue(label("trim.range", timeout: 45).exists)
        XCTAssertEqual(first.label, "Camera Recording")
        XCTAssertFalse(app.buttons["editor.merge"].firstMatch.isEnabled)
        tap("editor.add")
        let record = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "editor.add.camera", "Record Video"
        )).firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 10))
        record.tap()
        waitUntilMergeReady()
        XCTAssertEqual(app.buttons["clip.1"].firstMatch.label, "Camera Recording")
    }

    func testCropCaptionsAndEffectsExportThroughSharedCompositor() {
        launch()
        pickThree()
        tap("editor.crop")
        let left = app.sliders["crop.left"]
        XCTAssertTrue(left.waitForExistence(timeout: 15))
        left.adjust(toNormalizedSliderPosition: 0.26)
        XCTAssertNotEqual(label("crop.left.value").label, "0%")
        tap("panel.crop.back")
        tap("editor.captions")
        tap("caption.add")
        let textView = app.textViews["caption.text"].firstMatch
        let caption = textView.exists ? textView : app.textFields["caption.text"].firstMatch
        XCTAssertTrue(caption.waitForExistence(timeout: 15))
        for _ in 0..<3 where !caption.isHittable { app.swipeUp() }
        caption.tap()
        caption.typeText("Coastal days")
        XCTAssertEqual(caption.value as? String, "Coastal days")
        tap("panel.captions.back")
        tap("editor.effects")
        tap("filter.mono")
        tap("overlay.border")
        XCTAssertTrue(app.buttons["filter.mono"].firstMatch.isSelected)
        XCTAssertTrue(app.buttons["overlay.border"].firstMatch.isSelected)
        tap("panel.effects.back")
        tap("editor.merge")
        XCTAssertTrue(label("result.size", timeout: 140).label.contains("MB"))
    }

    private func launch(_ language: String = "en", code: String = "", reset: Bool = true, cameraFixture: Bool = false) {
        app.terminate()
        app.launchArguments = ["-seed", "-AppleLanguages", "(\(language))",
                               "-AppleLocale", locales[language] ?? "en_US"]
        if reset { app.launchArguments.append("-reset") }
        if cameraFixture { app.launchArguments.append("-camera-fixture") }
        app.launchEnvironment = ["VIDEO_MERGE_CODE": code]
        app.launch()
    }

    private func pickThree() {
        tap("home.pick")
        for index in 0..<3 { tap("seed.clip.\(index)") }
        tap("seed.add")
        waitUntilMergeReady()
    }

    private func waitUntilMergeReady() {
        let merge = app.buttons["editor.merge"].firstMatch
        XCTAssertTrue(merge.waitForExistence(timeout: 80))
        let enabled = XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"), object: merge
        )], timeout: 80)
        if enabled != .completed { print("MERGE-NOT-READY\n" + app.debugDescription) }
        XCTAssertEqual(enabled, .completed)
    }

    private func assertThirdClipVisible(file: StaticString = #filePath, line: UInt = #line) {
        let editor = app.scrollViews["editor.scroll"].firstMatch
        let middleClip = app.buttons["clip.1"].firstMatch
        let thirdClip = app.buttons["clip.2"].firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 15), app.debugDescription, file: file, line: line)
        for _ in 0..<4 where !middleClip.isHittable && !thirdClip.isHittable { editor.swipeUp() }
        if !thirdClip.isHittable {
            let timeline = editor.scrollViews["editor.timeline"].firstMatch
            XCTAssertTrue(timeline.waitForExistence(timeout: 15), app.debugDescription, file: file, line: line)
            if timeline.isHittable && !thirdClip.isHittable { timeline.swipeLeft() }
        }
        XCTAssertTrue(thirdClip.waitForExistence(timeout: 15), app.debugDescription, file: file, line: line)
        XCTAssertTrue(thirdClip.isHittable, app.debugDescription, file: file, line: line)
        XCTAssertEqual(thirdClip.label, "Sunset", app.debugDescription, file: file, line: line)
    }

    private func tap(_ id: String, timeout: TimeInterval = 20) {
        let button = app.buttons[id].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: timeout), id)
        for _ in 0..<4 where !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable, "\(id)\n\(app.debugDescription)")
        button.tap()
    }

    private func label(_ id: String, timeout: TimeInterval = 20) -> XCUIElement {
        let element = app.staticTexts[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: timeout), id)
        return element
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
