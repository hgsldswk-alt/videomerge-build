import AVFoundation
import AudioToolbox
import CoreMedia
import CoreVideo
import Foundation

struct MergePlan {
    let clips: [Clip]
    let settings: MergeSettings
    let junctions: [Junction: Transition]
    let music: Music?
    let fps: Int32
    let canvas: CGSize
    let timeline: Timeline
    let estimate: Estimate
    let date: Date

    init(clips: [Clip], settings: MergeSettings, junctions: [Junction: Transition], music: Music?) {
        self.clips = clips
        self.settings = settings
        self.junctions = junctions
        self.music = music
        let fps = settings.frameRate.resolve(clips.filter { !$0.isStill }.map(\.rate))
        self.fps = fps
        canvas = Ratio.resolve(settings.ratio, sizes: clips.map(\.croppedPresentation)).canvas(settings.quality)
        let transitions = zip(clips, clips.dropFirst()).map { lhs, rhs in
            junctions[Junction(lhs.id, rhs.id)] ?? settings.transition
        }
        timeline = Timeline(durations: clips.map(\.playDuration), transitions: transitions, fps: fps)
        estimate = Estimate(seconds: timeline.duration.seconds, quality: settings.quality, fps: fps)
        date = clips.first?.date ?? Date()
    }
}

enum MergeStage {
    case prepare, write, verify

    var key: String {
        switch self {
        case .prepare: return "progress.prepare"
        case .write: return "progress.write"
        case .verify: return "progress.verify"
        }
    }
}

struct MediaResult: Codable, Identifiable {
    var id: UUID
    let name: String
    let duration: Double
    let bytes: Int64
    let width: Int
    let height: Int
    let fps: Int
    let capture: Date
    let created: Date
    let sources: [String]
    var saved = false
}

enum Merger {
    struct Composition {
        let asset: AVMutableComposition
        let video: AVMutableVideoComposition
        let mix: AVMutableAudioMix

        func playerItem() -> AVPlayerItem {
            let item = AVPlayerItem(asset: asset)
            item.videoComposition = video
            item.audioMix = mix
            return item
        }
    }

    static func compose(_ plan: MergePlan, silenceURL: URL? = nil, preview: Bool = false,
                        prepared: (Int) async -> Void = { _ in }) async throws -> Composition {
        let composition = AVMutableComposition()
        let videoLanes = try (0..<2).map { _ in try track(in: composition, type: .video) }
        let audioLanes = try (0..<2).map { _ in try track(in: composition, type: .audio) }
        let parameters = audioLanes.map { AVMutableAudioMixInputParameters(track: $0) }
        var mixInputs = parameters
        var frames: [FrameLayer] = []
        let gainSum = max(1, (plan.music?.originalVolume ?? 1) + (plan.music?.musicVolume ?? 0))

        for (index, clip) in plan.clips.enumerated() {
            try Task.checkCancellation()
            await prepared(index + 1)
            let asset = AVURLAsset(url: clip.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let source = try await asset.loadTracks(withMediaType: .video).first else { throw MediaIssue.unsupported }
            let (bounds, natural, transform, formats) = try await source.load(
                .timeRange, .naturalSize, .preferredTransform, .formatDescriptions
            )
            let segment = plan.timeline.segments[index]
            let start = bounds.start + Timeline.time(clip.trim.start)
            let wanted = clip.speed == 1 ? segment.duration : CMTimeMultiplyByFloat64(segment.duration, multiplier: clip.speed)
            let range = CMTimeRange(start: start, duration: CMTimeMinimum(wanted, bounds.end - start))
            let lane = index % 2
            try videoLanes[lane].insertTimeRange(range, of: source, at: segment.start)
            if clip.speed != 1 {
                videoLanes[lane].scaleTimeRange(CMTimeRange(start: segment.start, duration: range.duration),
                                                toDuration: segment.duration)
            }
            let geometry = SourceGeometry(natural: natural, transform: transform, format: formats.first)
            frames.append(FrameLayer(id: videoLanes[lane].trackID, geometry: geometry, hdr: clip.hdr,
                                     appearance: clip.appearance, segment: segment))

            if clip.audible, let audio = try await asset.loadTracks(withMediaType: .audio).first {
                let audible = range.intersection(try await audio.load(.timeRange))
                if audible.duration > .zero {
                    try audioLanes[lane].insertTimeRange(audible, of: audio, at: segment.start + (audible.start - range.start))
                    let original = Float((plan.music?.originalVolume ?? 1) / gainSum)
                    parameters[lane].setVolume(original, at: segment.start)
                    if segment.incoming > .zero {
                        parameters[lane].setVolumeRamp(fromStartVolume: 0, toEndVolume: original,
                                                       timeRange: CMTimeRange(start: segment.start, duration: segment.incoming))
                    }
                    if segment.outgoing > .zero {
                        parameters[lane].setVolumeRamp(fromStartVolume: original, toEndVolume: 0,
                                                       timeRange: CMTimeRange(start: segment.start + segment.duration - segment.outgoing,
                                                                              duration: segment.outgoing))
                    }
                }
            }
        }

        if let music = plan.music {
            let asset = AVURLAsset(url: music.url)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else { throw MediaIssue.audio }
            let lane = try track(in: composition, type: .audio)
            let sourceRange = try await source.load(.timeRange)
            let end = music.loop ? plan.timeline.duration : min(plan.timeline.duration, sourceRange.duration)
            try repeatAudio(sourceRange, from: source, into: lane, until: end)
            let param = AVMutableAudioMixInputParameters(track: lane)
            let volume = Float(music.musicVolume / gainSum)
            param.setVolume(volume, at: .zero)
            let fade = min(Timeline.time(0.35), end)
            if fade > .zero {
                param.setVolumeRamp(fromStartVolume: volume, toEndVolume: 0,
                                    timeRange: CMTimeRange(start: end - fade, duration: fade))
            }
            mixInputs.append(param)
        }

        if let silenceURL {
            let asset = AVURLAsset(url: silenceURL)
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else { throw MediaIssue.output }
            let lane = try track(in: composition, type: .audio)
            try repeatAudio(try await source.load(.timeRange), from: source, into: lane, until: plan.timeline.duration)
        }

        let video = AVMutableVideoComposition()
        video.customVideoCompositorClass = MergeCompositor.self
        video.renderSize = preview ? plan.canvas.applying(CGAffineTransform(scaleX: 0.5, y: 0.5)) : plan.canvas
        if preview {
            video.renderSize = CGSize(width: (video.renderSize.width / 2).rounded(.down) * 2,
                                      height: (video.renderSize.height / 2).rounded(.down) * 2)
        }
        video.frameDuration = CMTime(value: 1, timescale: plan.fps)
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        var instructions: [MergeInstruction] = []
        for (index, segment) in plan.timeline.segments.enumerated() {
            let solo = segment.duration - segment.incoming - segment.outgoing
            if solo > .zero {
                instructions.append(MergeInstruction(CMTimeRange(start: segment.start + segment.incoming, duration: solo),
                                                     layers: [frames[index]], fill: plan.settings.fill,
                                                     mode: plan.settings.canvasMode))
            }
            if segment.outgoing > .zero {
                instructions.append(MergeInstruction(
                    CMTimeRange(start: segment.start + segment.duration - segment.outgoing, duration: segment.outgoing),
                    layers: [frames[index], frames[index + 1]], fill: plan.settings.fill,
                    mode: plan.settings.canvasMode
                ))
            }
        }
        video.instructions = instructions
        let mix = AVMutableAudioMix()
        mix.inputParameters = mixInputs.filter { param in
            composition.track(withTrackID: param.trackID)?.segments.contains { !$0.isEmpty } == true
        }
        return Composition(asset: composition, video: video, mix: mix)
    }

    static func export(_ plan: MergePlan, to url: URL, silenceURL: URL,
                       update: @escaping (MergeStage, Double?, Int?) async -> Void) async throws -> MediaResult {
        guard ProcessInfo.processInfo.thermalState != .critical else { throw MediaIssue.thermal }
        try Sandbox.checkSpace(plan.estimate.high + max(128_000_000, plan.estimate.high / 2),
                               near: url.deletingLastPathComponent())
        var completed = false
        defer { if !completed { Sandbox.remove(url) } }
        let composition = try await compose(plan, silenceURL: silenceURL) { await update(.prepare, nil, $0) }
        try Task.checkCancellation()

        let reader = try AVAssetReader(asset: composition.asset)
        reader.timeRange = CMTimeRange(start: .zero, duration: plan.timeline.duration)
        let videoOutput = AVAssetReaderVideoCompositionOutput(videoTracks: composition.asset.tracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        videoOutput.videoComposition = composition.video
        let audioOutput = AVAssetReaderAudioMixOutput(audioTracks: composition.asset.tracks(withMediaType: .audio),
            audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
        audioOutput.audioMix = composition.mix
        videoOutput.alwaysCopiesSampleData = false
        audioOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput), reader.canAdd(audioOutput) else { throw MediaIssue.output }
        reader.add(videoOutput)
        reader.add(audioOutput)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let metadata = AVMutableMetadataItem()
        metadata.identifier = .commonIdentifierCreationDate
        metadata.value = ISO8601DateFormatter().string(from: plan.date) as NSString
        metadata.dataType = kCMMetadataBaseDataType_UTF8 as String
        writer.metadata = [metadata]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: Int(plan.canvas.width), AVVideoHeightKey: Int(plan.canvas.height),
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: plan.estimate.videoBits, AVVideoExpectedSourceFrameRateKey: Int(plan.fps),
                AVVideoMaxKeyFrameIntervalKey: Int(plan.fps) * 2
            ]
        ])
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: plan.estimate.audioBits
        ])
        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else { throw MediaIssue.output }
        writer.add(videoInput)
        writer.add(audioInput)
        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        guard reader.startReading(), writer.startWriting() else { throw writer.error ?? reader.error ?? MediaIssue.output }
        writer.startSession(atSourceTime: .zero)
        await update(.write, 0, nil)

        var videoDone = false
        var audioDone = false
        var lastProgress = -1.0
        var lastSample = Date()
        while !videoDone || !audioDone {
            try Task.checkCancellation()
            if writer.status == .failed || reader.status == .failed {
                throw writer.error ?? reader.error ?? MediaIssue.output
            }
            var worked = false
            if !videoDone, videoInput.isReadyForMoreMediaData {
                let time = try autoreleasepool { () throws -> Double? in
                    guard let sample = videoOutput.copyNextSampleBuffer() else { return nil }
                    guard videoInput.append(sample) else { throw writer.error ?? MediaIssue.output }
                    return CMSampleBufferGetPresentationTimeStamp(sample).seconds
                }
                if let time {
                    let fraction = min(0.99, time / plan.timeline.duration.seconds)
                    if fraction - lastProgress >= 0.01 {
                        lastProgress = fraction
                        guard ProcessInfo.processInfo.thermalState != .critical else { throw MediaIssue.thermal }
                        await update(.write, fraction, nil)
                    }
                } else {
                    videoDone = true
                    videoInput.markAsFinished()
                }
                worked = true
            }
            if !audioDone, audioInput.isReadyForMoreMediaData {
                audioDone = try autoreleasepool {
                    guard let sample = audioOutput.copyNextSampleBuffer() else { return true }
                    guard audioInput.append(sample) else { throw writer.error ?? MediaIssue.output }
                    return false
                }
                if audioDone { audioInput.markAsFinished() }
                worked = true
            }
            if worked {
                lastSample = Date()
            } else {
                guard Date().timeIntervalSince(lastSample) < 30 else { throw writer.error ?? MediaIssue.output }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        guard reader.status == .completed else { throw reader.error ?? MediaIssue.output }
        writer.endSession(atSourceTime: plan.timeline.duration)
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? MediaIssue.output }
        try Task.checkCancellation()
        await update(.verify, nil, nil)
        let result = try await validate(url, plan: plan)
        try Task.checkCancellation()
        completed = true
        return result
    }

    static func makeSilence(at url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) { return }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000),
              let samples = buffer.floatChannelData?.pointee else { throw MediaIssue.output }
        buffer.frameLength = 48_000
        for index in 0..<48_000 { samples[index] = 0 }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        for _ in 0..<30 { try file.write(from: buffer) }
    }

    private static func validate(_ url: URL, plan: MergePlan) async throws -> MediaResult {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let duration = try await asset.load(.duration).seconds
        guard size > 0, abs(duration - plan.timeline.duration.seconds) <= 1 / Double(plan.fps) + 0.001,
              let video = try await asset.loadTracks(withMediaType: .video).first,
              let audio = try await asset.loadTracks(withMediaType: .audio).first else { throw MediaIssue.output }
        let (dimensions, rate, formats) = try await video.load(.naturalSize, .nominalFrameRate, .formatDescriptions)
        let audioFormats = try await audio.load(.formatDescriptions)
        guard dimensions == plan.canvas, rate.isFinite, rate > 0,
              formats.first.map({ CMFormatDescriptionGetMediaSubType($0) }) == kCMVideoCodecType_H264,
              audioFormats.first.map({ CMFormatDescriptionGetMediaSubType($0) }) == kAudioFormatMPEG4AAC else {
            throw MediaIssue.output
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: 160, height: 160)
        generator.requestedTimeToleranceBefore = Timeline.time(0.15)
        generator.requestedTimeToleranceAfter = Timeline.time(0.15)
        _ = try await generator.image(at: Timeline.time(duration * 0.5))
        return MediaResult(id: UUID(), name: "", duration: duration, bytes: Int64(size), width: Int(dimensions.width),
                           height: Int(dimensions.height), fps: Int(rate.rounded()), capture: plan.date, created: Date(),
                           sources: plan.clips.map(\.identity))
    }

    private static func track(in composition: AVMutableComposition, type: AVMediaType) throws -> AVMutableCompositionTrack {
        guard let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw MediaIssue.output }
        return track
    }

    private static func repeatAudio(_ range: CMTimeRange, from source: AVAssetTrack,
                                    into destination: AVMutableCompositionTrack, until end: CMTime) throws {
        guard range.duration > .zero else { throw MediaIssue.audio }
        var cursor = CMTime.zero
        while cursor < end {
            try Task.checkCancellation()
            let duration = min(end - cursor, range.duration)
            try destination.insertTimeRange(CMTimeRange(start: range.start, duration: duration), of: source, at: cursor)
            cursor = cursor + duration
        }
    }
}
