import AVFoundation
import CoreImage
import CoreVideo
import ImageIO
import UIKit

enum StillVideo {
    static func make(from url: URL, to output: URL, name: String, identity: String) async throws -> Clip {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1920
              ] as CFDictionary) else { throw MediaIssue.unsupported }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [String: Any]
        let exif = properties?[kCGImagePropertyExifDictionary as String] as? [String: Any]
        let date = captureDate(exif)
        let width = max(2, image.width / 2 * 2)
        let height = max(2, image.height / 2 * 2)
        let size = CGSize(width: width, height: height)
        let bounds = CGRect(origin: .zero, size: size)
        try Sandbox.checkSpace(32_000_000, near: output.deletingLastPathComponent())

        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [AVVideoExpectedSourceFrameRateKey: 6, AVVideoAllowFrameReorderingKey: false]
        ])
        let adapter = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ])
        guard writer.canAdd(input) else { throw MediaIssue.output }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? MediaIssue.output }
        defer { if writer.status == .writing { writer.cancelWriting() } }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        guard let pool = adapter.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess,
              let buffer else { throw MediaIssue.output }
        let foreground = CIImage(cgImage: image).transformed(by: CGAffineTransform(
            scaleX: size.width / CGFloat(image.width), y: size.height / CGFloat(image.height)
        ))
        let frame = foreground.composited(over: CIImage(color: .black).cropped(to: bounds))
        CIContext(options: [.cacheIntermediates: false]).render(
            frame, to: buffer, bounds: bounds, colorSpace: CGColorSpace(name: CGColorSpace.itur_709)!
        )
        let rate: CMTimeScale = 6
        let frameCount = Int(PhotoClip.maximumSeconds) * Int(rate)
        for index in 0..<frameCount {
            let deadline = ProcessInfo.processInfo.systemUptime + 15
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, ProcessInfo.processInfo.systemUptime < deadline
                else { throw writer.error ?? MediaIssue.output }
                try await Task.sleep(for: .milliseconds(5))
            }
            try Task.checkCancellation()
            guard adapter.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: rate))
            else { throw writer.error ?? MediaIssue.output }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: Timeline.time(PhotoClip.maximumSeconds))
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? MediaIssue.output }
        var clip = try await Clip.load(output, name: name, identity: identity, date: date)
        clip.isStill = true
        clip.trim.setEnd(PhotoClip.defaultSeconds, limit: clip.duration)
        return clip
    }

    private static func captureDate(_ exif: [String: Any]?) -> Date? {
        guard let date = exif?[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        if let offset = exif?["OffsetTimeOriginal"] as? String, !offset.isEmpty {
            formatter.dateFormat += "XXXXX"
            return formatter.date(from: date + offset)
        }
        return formatter.date(from: date)
    }
}
