import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreMedia
import CoreVideo
import UIKit

struct FrameLayer {
    let id: CMPersistentTrackID
    let geometry: SourceGeometry
    let hdr: Bool
    let appearance: ClipAppearance
    let segment: Timeline.Segment
}

final class MergeInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let layers: [FrameLayer]
    let fill: Fill
    let mode: CanvasMode
    let enablePostProcessing = false
    let passthroughTrackID = kCMPersistentTrackID_Invalid

    var containsTweening: Bool { layers.count == 2 || layers.contains { !$0.appearance.captions.isEmpty } }
    var requiredSourceTrackIDs: [NSValue]? { layers.map { NSNumber(value: $0.id) } }

    init(_ timeRange: CMTimeRange, layers: [FrameLayer], fill: Fill, mode: CanvasMode) {
        self.timeRange = timeRange
        self.layers = layers
        self.fill = fill
        self.mode = mode
    }
}

final class MergeCompositor: NSObject, AVVideoCompositing {
    private let queue = DispatchQueue(label: "videomerge.frames", qos: .userInitiated)
    private let outputSpace = CGColorSpace(name: CGColorSpace.itur_709)!
    private lazy var context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
        .workingFormat: CIFormat.RGBAh,
        .cacheIntermediates: false
    ])
    private let captionImages: NSCache<NSString, CIImage> = {
        let cache = NSCache<NSString, CIImage>()
        cache.totalCostLimit = 16 * 1024 * 1024
        cache.countLimit = 48
        return cache
    }()

    private lazy var toneMap = CIColorKernel(source: """
        kernel vec4 toneMap(__sample pixel) {
            vec3 rgb = max(pixel.rgb, vec3(0.0));
            float peak = max(rgb.r, max(rgb.g, rgb.b));
            float knee = 0.70;
            float above = max(peak - knee, 0.0);
            float compressed = min(peak, knee) + (1.0 - knee) * above / ((1.0 - knee) + above);
            return vec4(clamp(rgb * (compressed / max(peak, 0.00001)), 0.0, 1.0), pixel.a);
        }
        """)

    var supportsWideColorSourceFrames: Bool { true }
    var supportsHDRSourceFrames: Bool { true }
    var sourcePixelBufferAttributes: [String: Any]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [
            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelFormatType_32BGRA
        ], kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    var requiredPixelBufferAttributesForRenderContext: [String: Any] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
         kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    private let lock = NSLock()
    private var generation = 0

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func cancelAllPendingVideoCompositionRequests() {
        lock.lock()
        generation += 1
        lock.unlock()
    }

    private var currentGeneration: Int {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let token = currentGeneration
        queue.async {
            autoreleasepool {
                guard token == self.currentGeneration else { request.finishCancelledRequest(); return }
                do {
                    let buffer = try self.render(request)
                    if token == self.currentGeneration { request.finish(withComposedVideoFrame: buffer) }
                    else { request.finishCancelledRequest() }
                } catch {
                    request.finish(with: error)
                }
            }
        }
    }

    private func render(_ request: AVAsynchronousVideoCompositionRequest) throws -> CVPixelBuffer {
        guard let instruction = request.videoCompositionInstruction as? MergeInstruction,
              let target = request.renderContext.newPixelBuffer() else { throw MediaIssue.output }
        let bounds = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(target), height: CVPixelBufferGetHeight(target))
        let frames = try instruction.layers.map { layer -> CIImage in
            guard let buffer = request.sourceFrame(byTrackID: layer.id) else { throw MediaIssue.output }
            let image = try frame(buffer, layer: layer, bounds: bounds, fill: instruction.fill, mode: instruction.mode)
            return captions(layer, at: request.compositionTime, over: image, bounds: bounds)
        }
        guard let first = frames.first else { throw MediaIssue.output }
        var rendered = first
        if frames.count == 2 {
            let filter = CIFilter.dissolveTransition()
            filter.inputImage = first
            filter.targetImage = frames[1]
            let fraction = (request.compositionTime - instruction.timeRange.start).seconds / instruction.timeRange.duration.seconds
            filter.time = Float(min(max(0, fraction), 1))
            guard let output = filter.outputImage else { throw MediaIssue.output }
            rendered = output
        }
        CVBufferSetAttachment(target, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(target, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        context.render(rendered, to: target, bounds: bounds, colorSpace: outputSpace)
        return target
    }

    private func frame(_ buffer: CVPixelBuffer, layer: FrameLayer, bounds: CGRect, fill: Fill,
                       mode: CanvasMode) throws -> CIImage {
        var source = CIImage(cvPixelBuffer: buffer)
        if layer.hdr {
            guard let mapped = toneMap?.apply(extent: source.extent, arguments: [source]) else { throw MediaIssue.output }
            source = mapped
        }
        let pixels = source.extent.size
        let geometry = layer.geometry
        let natural = geometry.presentationSize(for: pixels)
        let transform = Framing.pixelsToAV(geometry.transform, pixels: pixels, natural: natural)
        let visible = geometry.visibleRect(in: pixels)
        let turned = visible.applying(transform).standardized
        source = source.cropped(to: CGRect(x: visible.minX, y: pixels.height - visible.maxY,
                                          width: visible.width, height: visible.height))
        let flipIn = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: pixels.height)
        let upright = flipIn.concatenating(transform)
            .concatenating(CGAffineTransform(translationX: -turned.minX, y: -turned.minY))
            .concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: turned.height))
        let crop = layer.appearance.crop.rect(in: turned.size)
        let region = CGRect(x: crop.minX, y: turned.height - crop.maxY, width: crop.width, height: crop.height)
        source = source.transformed(by: upright).cropped(to: region)
        source = filtered(source, using: layer.appearance)

        func placed(cover: Bool) -> CIImage {
            let rect = Framing.rect(region.size, on: bounds.size, cover: cover)
            let placement = CGAffineTransform(translationX: -region.minX, y: -region.minY)
                .concatenating(CGAffineTransform(scaleX: rect.width / region.width, y: rect.height / region.height))
                .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
            return source.transformed(by: placement)
        }

        let color: CIColor
        switch fill {
        case .charcoal, .blur: color = CIColor(red: 45.0 / 255, green: 49.0 / 255, blue: 66.0 / 255)
        case .cream: color = CIColor(red: 246.0 / 255, green: 200.0 / 255, blue: 95.0 / 255)
        case .black: color = .black
        }
        let backdrop = CIImage(color: color).cropped(to: bounds)
        var background = backdrop
        let fit = Framing.rect(region.size, on: bounds.size)
        if mode == .fit, fill == .blur, fit.width < bounds.width - 1 || fit.height < bounds.height - 1 {
            background = placed(cover: true).clampedToExtent()
                .applyingGaussianBlur(sigma: max(bounds.width, bounds.height) / 48)
                .cropped(to: bounds).composited(over: backdrop)
        }
        let framed = placed(cover: mode == .cover).composited(over: background).cropped(to: bounds)
        return overlaid(framed, using: layer.appearance, bounds: bounds)
    }

    private func filtered(_ source: CIImage, using appearance: ClipAppearance) -> CIImage {
        let amount = appearance.intensity
        switch appearance.filter {
        case .none: return source
        case .mono: return source.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 - amount])
        case .warm, .cool:
            let direction = appearance.filter == .warm ? 1.0 : -1.0
            return source.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500, y: 0),
                "inputTargetNeutral": CIVector(x: 6500 + direction * amount * 2200, y: 0)
            ])
        }
    }

    private func overlaid(_ source: CIImage, using appearance: ClipAppearance, bounds: CGRect) -> CIImage {
        let amount = appearance.intensity
        let edge = min(bounds.width, bounds.height)
        switch appearance.overlay {
        case .none: return source
        case .vignette:
            return source.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: amount * 1.7, kCIInputRadiusKey: edge * 0.45
            ]).cropped(to: bounds)
        case .light:
            let gradient = CIFilter.radialGradient()
            gradient.center = CGPoint(x: bounds.width * 0.05, y: bounds.height * 0.94)
            gradient.radius0 = 0
            gradient.radius1 = Float(max(bounds.width, bounds.height) * 0.75)
            gradient.color0 = CIColor(red: 1, green: 0.59, blue: 0.28, alpha: amount * 0.65)
            gradient.color1 = CIColor(red: 1, green: 0.59, blue: 0.28, alpha: 0)
            return gradient.outputImage?.cropped(to: bounds).composited(over: source) ?? source
        case .border:
            let width = edge * 0.026
            let strips = [
                CGRect(x: 0, y: 0, width: width, height: bounds.height),
                CGRect(x: bounds.maxX - width, y: 0, width: width, height: bounds.height),
                CGRect(x: width, y: 0, width: bounds.width - 2 * width, height: width),
                CGRect(x: width, y: bounds.maxY - width, width: bounds.width - 2 * width, height: width)
            ]
            let color = CIImage(color: CIColor(red: 1, green: 0.95, blue: 0.86, alpha: amount))
            return strips.reduce(source) { image, strip in color.cropped(to: strip).composited(over: image) }
        }
    }

    private func captions(_ layer: FrameLayer, at time: CMTime, over source: CIImage, bounds: CGRect) -> CIImage {
        let elapsed = (time - layer.segment.start).seconds
        let duration = layer.segment.duration.seconds
        var rendered = source
        for position in CaptionPosition.allCases {
            guard let (caption, motion) = layer.appearance.captions.reversed().lazy.compactMap({ caption in
                guard caption.position == position, let motion = caption.animation(at: elapsed, duration: duration)
                else { return nil as (ClipCaption, (opacity: Double, rise: Double))? }
                return (caption, motion)
            }).first, motion.opacity > 0, let image = captionImage(caption.text, size: bounds.size) else { continue }
            let y = min(max(0, bounds.height * position.offset - image.extent.height / 2),
                        bounds.height - image.extent.height) + motion.rise * bounds.height * 0.075
            let positioned = image.transformed(by: CGAffineTransform(
                translationX: (bounds.width - image.extent.width) / 2, y: y
            ))
            let opacity = CIVector(x: 0, y: 0, z: 0, w: motion.opacity)
            rendered = positioned.applyingFilter("CIColorMatrix", parameters: ["inputAVector": opacity])
                .composited(over: rendered).cropped(to: bounds)
        }
        return rendered
    }

    private func captionImage(_ text: String, size: CGSize) -> CIImage? {
        let key = "\(Int(size.width))x\(Int(size.height))|\(text)" as NSString
        if let cached = captionImages.object(forKey: key) { return cached }
        let edge = min(size.width, size.height)
        let padding = edge * 0.018
        let maxSize = CGSize(width: size.width * 0.88 - 2 * padding, height: size.height * 0.43 - 2 * padding)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byCharWrapping
        var pointSize = edge * 0.052
        var title = NSAttributedString(string: "")
        var measured = CGRect.zero
        for _ in 0..<12 {
            title = NSAttributedString(string: text, attributes: [
                .font: UIFont.systemFont(ofSize: pointSize, weight: .semibold),
                .foregroundColor: UIColor.white, .paragraphStyle: paragraph
            ])
            measured = title.boundingRect(with: CGSize(width: maxSize.width, height: .greatestFiniteMagnitude),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            if measured.height <= maxSize.height { break }
            pointSize *= 0.84
        }
        let width = ceil(min(maxSize.width, measured.width + 2) + 2 * padding)
        let height = ceil(min(maxSize.height, measured.height + 2) + 2 * padding)
        guard width > 0, height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let bitmap = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            UIColor.black.withAlphaComponent(0.66).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: padding * 0.65).fill()
            title.draw(with: rect.insetBy(dx: padding, dy: padding),
                       options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine], context: nil)
        }
        guard let image = bitmap.cgImage.map({ CIImage(cgImage: $0) }) else { return nil }
        captionImages.setObject(image, forKey: key, cost: Int(width * height * 4))
        return image
    }
}
