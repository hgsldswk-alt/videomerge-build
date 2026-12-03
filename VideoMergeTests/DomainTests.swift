import CoreGraphics
import CoreMedia
import XCTest

final class DomainTests: XCTestCase {
    func testFrameCropUsesUprightCoordinatesAndKeepsMinimumVisibleArea() {
        var crop = ClipCrop()
        crop.set(.left, to: 0.2)
        crop.set(.right, to: 0.1)
        crop.set(.top, to: 0.25)
        let rect = crop.rect(in: CGSize(width: 1080, height: 1920))
        XCTAssertEqual(rect.minX, 216, accuracy: 0.001)
        XCTAssertEqual(rect.minY, 480, accuracy: 0.001)
        XCTAssertEqual(rect.width, 756, accuracy: 0.001)
        XCTAssertEqual(rect.height, 1440, accuracy: 0.001)
        crop.set(.right, to: 1)
        XCTAssertEqual(crop.rect(in: CGSize(width: 1080, height: 1920)).width, 108, accuracy: 0.001)
    }

    func testCanvasFillCoversBothAxesAndDecodesOldSettings() throws {
        let canvas = CGSize(width: 1080, height: 1920)
        let landscape = CGSize(width: 1920, height: 1080)
        let full = Framing.rect(landscape, on: canvas, cover: true)
        XCTAssertTrue(full.contains(CGRect(origin: .zero, size: canvas)))
        XCTAssertEqual(full.midX, canvas.width / 2, accuracy: 0.001)
        XCTAssertGreaterThan(full.width, canvas.width)
        let legacy = Data(#"{"ratio":"V","transition":"FADE","fill":"BLUR","quality":1080,"frameRate":30}"#.utf8)
        var settings = try JSONDecoder().decode(MergeSettings.self, from: legacy)
        XCTAssertEqual(settings.canvasMode, .fit)
        settings.canvasMode = .cover
        XCTAssertEqual(MergeSettings.from(code: settings.code)?.canvasMode, .cover)
        XCTAssertEqual(MergeSettings.from(code: "MERGE1:V,FADE,BLUR", preserving: settings)?.canvasMode, .fit)
        XCTAssertEqual(try JSONDecoder().decode(MergeSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    func testCaptionWindowAndAnimationUseTrimmedPlaybackTime() throws {
        var caption = ClipCaption()
        caption.text = "海岸の写真"
        caption.setTime(0.25, start: true)
        caption.setTime(0.75, start: false)
        caption.motion = .slide
        XCTAssertNil(caption.animation(at: 0.9, duration: 4))
        let opening = try XCTUnwrap(caption.animation(at: 1.15, duration: 4))
        XCTAssertEqual(opening.opacity, 0.5, accuracy: 0.001)
        XCTAssertEqual(opening.rise, -0.5, accuracy: 0.001)
        XCTAssertEqual(caption.animation(at: 2, duration: 4)?.opacity, 1)
        XCTAssertNil(caption.animation(at: 3, duration: 4))
        caption.motion = .none
        XCTAssertEqual(caption.animation(at: 1, duration: 4)?.opacity, 1)
        caption.motion = .fade
        XCTAssertEqual(caption.animation(at: 1, duration: 4)?.opacity, 0)
    }

    func testClipAppearancePersistsFilterOverlayCropAndCaptionIndependently() throws {
        var appearance = ClipAppearance()
        appearance.crop.set(.bottom, to: 0.25)
        appearance.filter = .mono
        appearance.overlay = .light
        appearance.intensity = 0.85
        var caption = ClipCaption()
        caption.text = "週末🌊"
        appearance.captions = [caption]
        let decoded = try JSONDecoder().decode(ClipAppearance.self, from: JSONEncoder().encode(appearance))
        XCTAssertEqual(decoded, appearance)
        XCTAssertEqual(decoded.filter, .mono)
        XCTAssertEqual(decoded.overlay, .light)
        XCTAssertEqual(ClipAppearance().overlay, .none)
    }

    func testAutoRatioUsesMajorityAndFirstInATie() {
        let l = CGSize(width: 1920, height: 1080)
        let p = CGSize(width: 1080, height: 1920)
        let s = CGSize(width: 1080, height: 1080)
        XCTAssertEqual(Ratio.resolve(.auto, sizes: [l, p, p, s]), .portrait)
        XCTAssertEqual(Ratio.resolve(.auto, sizes: [s, p, l, s, p]), .square)
        XCTAssertEqual(Ratio.resolve(.square, sizes: [p, p]), .square)
        XCTAssertEqual(Ratio.portrait.canvas(.full), CGSize(width: 1080, height: 1920))
        XCTAssertEqual(Ratio.landscape.canvas(.hd), CGSize(width: 1280, height: 720))
    }

    func testRotationMirrorAndLetterboxRect() {
        let size = CGSize(width: 1920, height: 1080)
        let clockwise = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let flipped = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: 1920, ty: 0)
        XCTAssertEqual(Framing.oriented(size, by: clockwise), CGRect(x: 0, y: 0, width: 1080, height: 1920))
        XCTAssertEqual(Framing.oriented(size, by: flipped).size, size)
        let canvas = CGSize(width: 1920, height: 1080)
        let display = Framing.oriented(size, by: clockwise).size
        let fit = Framing.rect(display, on: canvas)
        XCTAssertEqual(fit.midX, 960, accuracy: 0.0001)
        XCTAssertEqual(fit.midY, 540, accuracy: 0.0001)
        XCTAssertEqual(fit.width, 607.5, accuracy: 0.0001)
        XCTAssertEqual(fit.height, 1080, accuracy: 0.0001)
        let cover = Framing.rect(display, on: canvas, cover: true)
        XCTAssertEqual(cover.width, 1920, accuracy: 0.0001)
        XCTAssertGreaterThan(cover.height, 1080)
        let pixels = CGSize(width: 960, height: 540)
        let adjusted = Framing.pixelsToAV(clockwise, pixels: pixels, natural: size)
        XCTAssertEqual(Framing.oriented(pixels, by: adjusted).size, display)
    }

    func testFrameRateAndEstimate() {
        XCTAssertEqual(FrameRate.fixed.resolve([60, 59.94, 24]), 30)
        XCTAssertEqual(FrameRate.majority.resolve([23.976, 59.94, 24, 25]), 24)
        XCTAssertEqual(FrameRate.majority.resolve([.nan, 0, .infinity]), 30)
        XCTAssertEqual(FrameRate.majority.resolve([59.94, 23.976]), 60)
        let hd = Estimate(seconds: 49, quality: .hd, fps: 30)
        let full = Estimate(seconds: 49, quality: .full, fps: 30)
        XCTAssertLessThan(hd.high, full.high)
        XCTAssertLessThan(full.low, 49_784_000)
        XCTAssertGreaterThan(full.high, 49_784_000)
        XCTAssertGreaterThan(Estimate(seconds: 49, quality: .full, fps: 60).high, full.high)
        XCTAssertEqual(Estimate(seconds: 0, quality: .full, fps: 30).low, 0)
    }

    func testTrimAndTransitionDuration() {
        var trim = Trim(duration: 5)
        trim.setStart(1)
        trim.setEnd(4, limit: 5)
        XCTAssertEqual(trim.duration, 3)
        trim.setStart(10)
        XCTAssertEqual(trim.duration, 0.1, accuracy: 0.0001)
        let range = Timeline(durations: [4, 3, 6], transitions: [.fade, .cut], fps: 30)
        XCTAssertEqual(range.segments[1].start.seconds, 4 - 7.0 / 30, accuracy: 0.0001)
        XCTAssertEqual(range.duration.seconds, 13 - 7.0 / 30, accuracy: 0.0001)
        let short = Timeline(durations: [4, 0.1, 4], transitions: [.fade, .fade], fps: 30)
        XCTAssertEqual(short.duration.seconds, 8.1, accuracy: 0.0001)
        XCTAssertEqual(Timeline(durations: [], transitions: [], fps: 30).duration, .zero)
    }

    func testPresetWhitelistVersionAndLength() {
        var original = MergeSettings()
        original.quality = .hd
        original.frameRate = .majority
        let code = "MERGE1:V,FADE,BLUR"
        let input = MergeSettings.from(code: code, preserving: original)
        XCTAssertEqual(input?.code, code)
        XCTAssertEqual(input?.quality, .hd)
        XCTAssertEqual(input?.frameRate, .majority)
        for bad in ["MERGE2:V,FADE,BLUR", "MERGE1:V,BLUR,FADE", "MERGE1:V,,BLUR", "MERGE1:V,FADE,WHITE",
                    "MERGE1:V,FADE,BLUR,X", "MERGE1:🚫,FADE,BLUR", "MERGE1:../,FADE,BLUR"] {
            XCTAssertNil(MergeSettings.from(code: bad), bad)
        }
        let limit = String(repeating: " ", count: 64 - code.count) + code
        XCTAssertNotNil(MergeSettings.from(code: limit))
        XCTAssertNil(MergeSettings.from(code: limit + " "))
    }

    func testMilestonesPersistAndEachFiresOnce() throws {
        var usage = Usage()
        let first = (0..<10).map(String.init)
        usage.recordDelivery(sources: first)
        usage.recordDelivery(sources: first)
        XCTAssertEqual(usage.claimMilestone(), 10)
        XCTAssertNil(usage.claimMilestone())
        usage.recordDelivery(sources: (0..<50).map(String.init))
        usage = try JSONDecoder().decode(Usage.self, from: JSONEncoder().encode(usage))
        XCTAssertEqual(usage.claimMilestone(), 50)
        usage.recordDelivery(sources: (0..<51).map(String.init))
        XCTAssertNil(usage.claimMilestone())
    }

    func testFirstSuccessRequestsReviewOncePerVersionAtIdle() throws {
        var usage = Usage()
        XCTAssertFalse(usage.claimReview(version: "1.0", idle: true))
        usage.merged()
        XCTAssertFalse(usage.claimReview(version: "1.0", idle: false))
        XCTAssertTrue(usage.claimReview(version: "1.0", idle: true))
        usage = try JSONDecoder().decode(Usage.self, from: JSONEncoder().encode(usage))
        XCTAssertFalse(usage.claimReview(version: "1.0", idle: true))
        XCTAssertTrue(usage.claimReview(version: "1.1", idle: true))
    }

    func testDraftRejectsInvalidFilenamesAndPreservesOrder() throws {
        let first = ShareDraft.Entry(filename: "01.mov", title: "Second")
        let second = ShareDraft.Entry(filename: "02.mp4", title: "First")
        XCTAssertEqual(try ShareDraft(version: 1, items: [first, second]).validated().map(\.title), ["Second", "First"])
        XCTAssertThrowsError(try ShareDraft(version: 1, items: [second, first]).validated())
        XCTAssertThrowsError(try ShareDraft(version: 1, items: [.init(filename: "../01.mov", title: "x")]).validated())
        XCTAssertThrowsError(try ShareDraft(version: 1, items: [first, first]).validated())
        XCTAssertThrowsError(try ShareDraft(version: 2, items: [first]).validated())
    }
}
