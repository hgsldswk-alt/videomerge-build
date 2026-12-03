import Foundation
import CoreGraphics
import CoreMedia

enum Ratio: String, CaseIterable, Codable, Sendable {
    case auto = "A", portrait = "V", landscape = "H", square = "S"

    var label: String {
        switch self {
        case .auto: return "ratio.auto"
        case .portrait: return "9:16"
        case .landscape: return "16:9"
        case .square: return "1:1"
        }
    }

    static func direction(_ size: CGSize) -> Ratio {
        if abs(size.width - size.height) <= max(size.width, size.height) * 0.01 { return .square }
        return size.width > size.height ? .landscape : .portrait
    }

    static func resolve(_ selection: Ratio, sizes: [CGSize]) -> Ratio {
        guard selection == .auto else { return selection }
        let order = sizes.map(direction)
        let counts = Dictionary(grouping: order, by: { $0 }).mapValues(\.count)
        let maximum = counts.values.max()
        return order.first { counts[$0] == maximum } ?? .landscape
    }

    func canvas(_ quality: Quality) -> CGSize {
        let edge = CGFloat(quality.longEdge)
        let short = (edge * 9 / 16 / 2).rounded(.down) * 2
        switch self {
        case .portrait: return CGSize(width: short, height: edge)
        case .square: return CGSize(width: short, height: short)
        default: return CGSize(width: edge, height: short)
        }
    }
}

enum Fill: String, CaseIterable, Codable, Sendable {
    case charcoal = "GRAY", cream = "CREAM", black = "BLACK", blur = "BLUR"
    var key: String { "fill." + rawValue.lowercased() }
}

enum Transition: String, CaseIterable, Codable, Sendable {
    case cut = "CUT", fade = "FADE"
    var key: String { "transition." + rawValue.lowercased() }
}

enum Quality: Int, CaseIterable, Codable, Sendable {
    case hd = 720, full = 1080
    var longEdge: Int { self == .full ? 1920 : 1280 }
}

enum FrameRate: Int, CaseIterable, Codable, Sendable {
    case fixed = 30, majority = 0

    func resolve(_ sourceRates: [Float]) -> Int32 {
        guard self == .majority else { return 30 }
        let supported = [24, 25, 30, 50, 60]
        let ordered = sourceRates.filter { $0.isFinite && $0 >= 1 }.compactMap { rate in
            supported.min { abs(Float($0) - rate) < abs(Float($1) - rate) }
        }
        let counts = Dictionary(grouping: ordered, by: { $0 }).mapValues(\.count)
        return Int32(ordered.first { counts[$0] == counts.values.max() } ?? 30)
    }
}

enum CanvasMode: String, CaseIterable, Codable, Sendable {
    case fit, cover
    var key: String { "canvas." + rawValue }
}

enum CropEdge: String, CaseIterable, Sendable {
    case left, right, top, bottom
    var opposite: Self {
        switch self {
        case .left: return .right
        case .right: return .left
        case .top: return .bottom
        case .bottom: return .top
        }
    }
}

struct ClipCrop: Codable, Hashable, Sendable {
    private var left = 0.0
    private var right = 0.0
    private var top = 0.0
    private var bottom = 0.0

    subscript(edge: CropEdge) -> Double {
        switch edge {
        case .left: return left
        case .right: return right
        case .top: return top
        case .bottom: return bottom
        }
    }

    mutating func set(_ edge: CropEdge, to value: Double) {
        let margin = min(max(0, value), max(0, 0.9 - self[edge.opposite]))
        switch edge {
        case .left: left = margin
        case .right: right = margin
        case .top: top = margin
        case .bottom: bottom = margin
        }
    }

    func rect(in size: CGSize) -> CGRect {
        CGRect(x: left * size.width, y: top * size.height,
               width: (1 - left - right) * size.width, height: (1 - top - bottom) * size.height)
    }
}

enum ClipFilter: String, CaseIterable, Codable, Sendable {
    case none, mono, warm, cool
    var key: String { "filter." + rawValue }
}

enum ClipOverlay: String, CaseIterable, Codable, Sendable {
    case none, vignette, light, border
    var key: String { "overlay." + rawValue }
}

enum CaptionPosition: String, CaseIterable, Codable, Sendable {
    case top, middle, bottom
    var key: String { "caption." + rawValue }
    var offset: Double {
        switch self {
        case .top: return 0.87
        case .middle: return 0.5
        case .bottom: return 0.13
        }
    }
}

enum CaptionMotion: String, CaseIterable, Codable, Sendable {
    case none, fade, slide
    var key: String { "caption.motion." + rawValue }
}

struct ClipCaption: Identifiable, Codable, Hashable, Sendable {
    static let limit = 8
    static let characterLimit = 120
    var id = UUID()
    var text = ""
    var position: CaptionPosition = .bottom
    var motion: CaptionMotion = .fade
    private(set) var start = 0.0
    private(set) var end = 1.0

    mutating func setTime(_ fraction: Double, start isStart: Bool) {
        if isStart { start = min(max(0, fraction), end - 0.02) }
        else { end = max(min(1, fraction), start + 0.02) }
    }

    func animation(at elapsed: Double, duration: Double) -> (opacity: Double, rise: Double)? {
        let lower = start * duration
        let upper = end * duration
        guard elapsed >= lower, elapsed < upper, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let ramp = min(0.3, (upper - lower) / 3)
        let progress = min(1, (elapsed - lower) / ramp, (upper - elapsed) / ramp)
        switch motion {
        case .none: return (1, 0)
        case .fade: return (progress, 0)
        case .slide: return (progress, progress - 1)
        }
    }
}

struct ClipAppearance: Codable, Hashable, Sendable {
    var crop = ClipCrop()
    var filter: ClipFilter = .none
    var overlay: ClipOverlay = .none
    var intensity = 0.65
    var captions: [ClipCaption] = []
}

enum PhotoClip {
    static let defaultSeconds = 3.0
    static let maximumSeconds = 10.0
}

struct MergeSettings: Codable, Equatable, Sendable {
    static let prefix = "MERGE1:"
    static let maxCodeLength = 64

    var ratio: Ratio = .auto
    var transition: Transition = .cut
    var fill: Fill = .charcoal
    var quality: Quality = .full
    var frameRate: FrameRate = .fixed
    private var savedCanvasMode: CanvasMode?
    var canvasMode: CanvasMode {
        get { savedCanvasMode ?? .fit }
        set { savedCanvasMode = newValue == .fit ? nil : newValue }
    }

    var code: String {
        Self.prefix + ([ratio.rawValue, transition.rawValue, fill.rawValue]
            + (canvasMode == .cover ? [CanvasMode.cover.rawValue] : [])).joined(separator: ",")
    }

    static func from(code input: String, preserving original: Self = .init()) -> Self? {
        guard input.utf8.count <= maxCodeLength else { return nil }
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix(prefix) else { return nil }
        let parts = value.dropFirst(prefix.count).split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 3 || (parts.count == 4 && parts[3] == Substring(CanvasMode.cover.rawValue)),
              let ratio = Ratio(rawValue: String(parts[0])),
              let transition = Transition(rawValue: String(parts[1])),
              let fill = Fill(rawValue: String(parts[2])) else { return nil }
        var settings = original
        settings.ratio = ratio
        settings.transition = transition
        settings.fill = fill
        settings.canvasMode = parts.count == 4 ? .cover : .fit
        return settings
    }
}

struct Junction: Codable, Hashable, Sendable {
    let first: UUID
    let second: UUID

    init(_ first: UUID, _ second: UUID) {
        self.first = first
        self.second = second
    }
}

struct Trim: Codable, Equatable, Sendable {
    static let minimum = 0.1
    private(set) var start: Double
    private(set) var end: Double
    var duration: Double { end - start }

    init(duration: Double) {
        start = 0
        end = duration
    }

    mutating func setStart(_ value: Double) {
        start = min(max(0, value), max(0, end - Self.minimum))
    }

    mutating func setEnd(_ value: Double, limit: Double) {
        end = min(limit, max(start + Self.minimum, value))
    }
}

struct Timeline {
    static let scale: CMTimeScale = 60_000
    static let fadeSeconds = 0.25

    struct Segment {
        let start: CMTime
        let duration: CMTime
        let incoming: CMTime
        let outgoing: CMTime
    }

    let segments: [Segment]
    let duration: CMTime

    static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: scale) }

    init(durations: [Double], transitions: [Transition], fps: Int32) {
        let lengths = durations.map(Self.time)
        let frame = 1 / Double(fps)
        let overlaps = lengths.indices.dropLast().map { index -> CMTime in
            guard transitions.indices.contains(index), transitions[index] == .fade else { return .zero }
            let maximum = min(Self.fadeSeconds, min(lengths[index].seconds, lengths[index + 1].seconds) / 2)
            let frames = (maximum / frame + 0.0001).rounded(.down)
            return frames >= 2 ? Self.time(frames * frame) : .zero
        }
        var cursor = CMTime.zero
        var parts: [Segment] = []
        for (index, length) in lengths.enumerated() {
            let incoming = index > 0 ? overlaps[index - 1] : .zero
            let outgoing = index < overlaps.count ? overlaps[index] : .zero
            parts.append(Segment(start: cursor, duration: length, incoming: incoming, outgoing: outgoing))
            cursor = cursor + length - outgoing
        }
        segments = parts
        duration = cursor
    }
}

enum Framing {
    static func oriented(_ size: CGSize, by transform: CGAffineTransform) -> CGRect {
        CGRect(origin: .zero, size: size).applying(transform).standardized
    }

    static func rect(_ size: CGSize, on canvas: CGSize, cover: Bool = false) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let sx = canvas.width / size.width
        let sy = canvas.height / size.height
        let scale = cover ? max(sx, sy) : min(sx, sy)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: (canvas.width - width) / 2, y: (canvas.height - height) / 2, width: width, height: height)
    }

    static func pixelsToAV(_ transform: CGAffineTransform, pixels: CGSize, natural: CGSize) -> CGAffineTransform {
        let scaled = CGAffineTransform(scaleX: natural.width / pixels.width, y: natural.height / pixels.height)
        return scaled.concatenating(transform)
    }
}

struct Estimate {
    let videoBits: Int
    let audioBits = 128_000
    let low: Int64
    let high: Int64

    init(seconds: Double, quality: Quality, fps: Int32) {
        let base = quality == .full ? 8_000_000.0 : 4_000_000.0
        videoBits = Int(base * sqrt(Double(fps) / 30))
        let nominal = max(0, seconds) * Double(videoBits + audioBits) / 8
        low = Int64(nominal * 0.85)
        high = Int64(nominal * 1.15 + 32_768)
    }
}

struct Usage: Codable, Equatable {
    private(set) var successfulMerge = false
    private(set) var requestedVersion: String?
    private(set) var seen: Set<String> = []
    private(set) var delivered: Set<Int> = []
    private(set) var pending: Set<Int> = []

    mutating func merged() { successfulMerge = true }

    mutating func claimReview(version: String, idle: Bool) -> Bool {
        guard idle, successfulMerge, requestedVersion != version else { return false }
        requestedVersion = version
        return true
    }

    var earnedMilestones: [Int] { delivered.union(pending).sorted() }

    mutating func recordDelivery(sources: [String]) {
        for id in sources where seen.count < 50 { seen.insert(id) }
        for threshold in [10, 50] where seen.count >= threshold && !delivered.contains(threshold) {
            pending.insert(threshold)
        }
    }

    mutating func claimMilestone() -> Int? {
        guard let threshold = pending.min() else { return nil }
        pending.remove(threshold)
        delivered.insert(threshold)
        return threshold
    }
}
