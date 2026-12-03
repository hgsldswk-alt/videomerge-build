import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import CryptoKit
import UIKit

enum MediaIssue: Error {
    case unsupported, protected, audio, space, output, photos, cloud, thermal
    var key: String {
        switch self {
        case .unsupported: return "error.video"
        case .protected: return "error.protected"
        case .audio: return "error.audio"
        case .space: return "error.space"
        case .thermal: return "error.thermal"
        case .output: return "error.output"
        case .photos: return "error.photos"
        case .cloud: return "error.cloud"
        }
    }
}

struct SourceGeometry {
    let natural: CGSize
    let transform: CGAffineTransform
    let aperture: CGRect
    let encoded: CGSize

    init(natural: CGSize, transform: CGAffineTransform, format: CMFormatDescription?) {
        self.transform = transform
        if let format {
            let encodedSize = CMVideoFormatDescriptionGetDimensions(format)
            let full = CGRect(x: 0, y: 0, width: Int(encodedSize.width), height: Int(encodedSize.height))
            let clean = CMVideoFormatDescriptionGetCleanAperture(format, originIsAtTopLeft: true).intersection(full)
            let display = CMVideoFormatDescriptionGetPresentationDimensions(format, usePixelAspectRatio: true,
                                                                            useCleanAperture: false)
            if full.width > 0, full.height > 0, !clean.isEmpty, display.width > 0, display.height > 0 {
                self.natural = display
                encoded = full.size
                aperture = CGRect(x: clean.minX / full.width, y: clean.minY / full.height,
                                  width: clean.width / full.width, height: clean.height / full.height)
                return
            }
        }
        self.natural = natural
        encoded = natural
        aperture = CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    var displayedSize: CGSize {
        Framing.oriented(CGSize(width: natural.width * aperture.width, height: natural.height * aperture.height),
                         by: transform).size
    }

    private func isAlreadyCropped(_ pixels: CGSize) -> Bool {
        let clean = CGSize(width: encoded.width * aperture.width, height: encoded.height * aperture.height)
        return pixels == clean && pixels != encoded
    }

    func presentationSize(for pixels: CGSize) -> CGSize {
        guard isAlreadyCropped(pixels) else { return natural }
        return CGSize(width: natural.width * aperture.width, height: natural.height * aperture.height)
    }

    func visibleRect(in pixels: CGSize) -> CGRect {
        guard !isAlreadyCropped(pixels) else { return CGRect(origin: .zero, size: pixels) }
        return CGRect(x: pixels.width * aperture.minX, y: pixels.height * aperture.minY,
                      width: pixels.width * aperture.width, height: pixels.height * aperture.height)
    }
}

struct Clip: Identifiable {
    var id = UUID()
    let url: URL
    let name: String
    let identity: String
    let date: Date?
    let presentation: CGSize
    let rate: Float
    let hdr: Bool
    let thumbnail: UIImage?
    let duration: Double
    var trim: Trim
    var isStill = false
    var appearance = ClipAppearance()
    var muted = false
    var speed: Double = 1
    static let speeds: [Double] = [1, 1.5, 2, 0.5]
    var playDuration: Double { trim.duration / speed }
    var audible: Bool { !isStill && !muted && speed == 1 }
    var croppedPresentation: CGSize { appearance.crop.rect(in: presentation).size }

    static func load(_ url: URL, name: String, identity: String, date inherited: Date? = nil) async throws -> Clip {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let protectedContent = try await asset.load(.hasProtectedContent)
        guard !protectedContent else { throw MediaIssue.protected }
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MediaIssue.unsupported }
        let (natural, transform, range, rate, formats) = try await track.load(
            .naturalSize, .preferredTransform, .timeRange, .nominalFrameRate, .formatDescriptions
        )
        let size = SourceGeometry(natural: natural, transform: transform, format: formats.first).displayedSize
        let seconds = range.duration.seconds
        guard seconds.isFinite, seconds >= Trim.minimum, size.width > 0, size.height > 0 else {
            throw MediaIssue.unsupported
        }
        let hdr = formats.contains { format in
            let value = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            return value == kCVImageBufferTransferFunction_ITU_R_2100_HLG as String
                || value == kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String
                || CMFormatDescriptionGetMediaSubType(format) == 0x64766831
                || CMFormatDescriptionGetMediaSubType(format) == 0x64766865
        }
        let creation = try? await asset.load(.creationDate)
        let recorded = try? await creation?.load(.dateValue)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.apertureMode = .cleanAperture
        generator.maximumSize = CGSize(width: 360, height: 360)
        let frame = await Self.thumbnail(generator, at: range.start + Timeline.time(min(seconds / 5, 1)))
        try Task.checkCancellation()
        return Clip(url: url, name: name, identity: identity, date: inherited ?? recorded,
                    presentation: size, rate: rate, hdr: hdr, thumbnail: frame.map { UIImage(cgImage: $0) },
                    duration: seconds, trim: Trim(duration: seconds))
    }

    private static func thumbnail(_ generator: AVAssetImageGenerator, at time: CMTime, timeout: Double = 5) async -> CGImage? {
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
            let requests = DispatchQueue(label: "com.hgsldswk.videomerge.thumbnail", qos: .userInitiated)
            requests.async {
                generator.generateCGImageAsynchronously(for: time) { image, _, _ in
                    if once.claim() { continuation.resume(returning: image) }
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if once.claim() {
                    continuation.resume(returning: nil)
                    requests.async { generator.cancelAllCGImageGeneration() }
                }
            }
        }
    }
}

struct Music {
    let url: URL
    let name: String
    var originalVolume = 0.80
    var musicVolume = 0.20
    var loop = true

    static func open(_ url: URL, name: String) async throws -> Music {
        let asset = AVURLAsset(url: url)
        let protectedContent = try await asset.load(.hasProtectedContent)
        guard !protectedContent, let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw MediaIssue.audio
        }
        let duration = try await track.load(.timeRange).duration.seconds
        guard duration.isFinite, duration >= Trim.minimum else { throw MediaIssue.audio }
        return Music(url: url, name: name)
    }
}

enum Sandbox {
    static func directory(_ name: String, parent: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let url = parent.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    static func checkSpace(_ size: Int64, near url: URL) throws {
        let volume = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        if let available = volume.volumeAvailableCapacityForImportantUsage, available < size {
            throw MediaIssue.space
        }
    }

    static func copy(_ source: URL, to target: URL) throws -> String {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        var error: NSError?
        var outcome: Result<String, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &error) { readable in
            outcome = Result {
                let attributes = try readable.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard attributes.isRegularFile == true else { throw MediaIssue.unsupported }
                try checkSpace(Int64(attributes.fileSize ?? 0) + 32_000_000, near: target.deletingLastPathComponent())
                let input = try FileHandle(forReadingFrom: readable)
                defer { try? input.close() }
                guard FileManager.default.createFile(atPath: target.path, contents: nil) else { throw MediaIssue.space }
                let output = try FileHandle(forWritingTo: target)
                defer { try? output.close() }
                var hash = SHA256()
                while true {
                    try Task.checkCancellation()
                    let count = try autoreleasepool { () throws -> Int in
                        guard let bytes = try input.read(upToCount: 1_048_576), !bytes.isEmpty else { return 0 }
                        hash.update(data: bytes)
                        try output.write(contentsOf: bytes)
                        return bytes.count
                    }
                    if count == 0 { break }
                }
                try output.close()
                return hash.finalize().map { String(format: "%02x", $0) }.joined()
            }
        }
        do {
            if let error { throw error }
            guard let outcome else { throw MediaIssue.unsupported }
            return try outcome.get()
        } catch {
            remove(target)
            throw error
        }
    }
}
