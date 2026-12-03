import AVFoundation
import SwiftUI
import UIKit

@MainActor
final class Playback: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var time = 0.0
    @Published private(set) var playing = false
    @Published private(set) var ready = false
    @Published private(set) var showsVideo = false
    private var observer: Any?
    private var ended: NSObjectProtocol?

    init() {
        player.actionAtItemEnd = .pause
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] time in
            Task { @MainActor in self?.time = time.seconds }
        }
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) {
            [weak self] note in
            Task { @MainActor in
                guard let self, let item = note.object as? AVPlayerItem, item === self.player.currentItem else { return }
                self.playing = false
            }
        }
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
        if let ended { NotificationCenter.default.removeObserver(ended) }
    }

    func install(_ item: AVPlayerItem?, seek: Double = 0, showVideo: Bool = true) {
        pause()
        player.replaceCurrentItem(with: item)
        ready = item != nil
        showsVideo = ready && showVideo
        time = seek
        if item != nil { self.seek(seek) }
    }

    func seek(_ seconds: Double) {
        player.seek(to: Timeline.time(max(0, seconds)), toleranceBefore: .zero, toleranceAfter: .zero)
        time = seconds
    }

    func play(total: Double) {
        if time >= total - 0.12 { seek(0) }
        showsVideo = true
        player.play()
        playing = true
    }

    func pause() {
        player.pause()
        playing = false
    }
}

@MainActor
struct PreviewCard<Trailing: View>: View {
    @ObservedObject var playback: Playback
    let thumbnail: UIImage?
    let thumbnailSize: CGSize?
    let canvas: CGSize
    let fill: Fill
    let total: Double
    let title: String
    let id: String
    let play: () -> Void
    var crop = ClipCrop()
    var mode: CanvasMode = .fit
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in
                let stage = proxy.size
                let boundary = Framing.rect(canvas, on: stage)
                ZStack {
                    Theme.ink
                    ZStack {
                        background
                        if let thumbnail, let source = thumbnailSize {
                            if mode == .fit, fill == .blur {
                                still(thumbnail, size: source, canvas: boundary.size, cover: true)
                                    .blur(radius: 12)
                            }
                            still(thumbnail, size: source, canvas: boundary.size, cover: mode == .cover)
                        }
                    }
                    .frame(width: boundary.width, height: boundary.height).clipped()
                    if playback.showsVideo { PlayerSurface(player: playback.player) }
                    Button(action: play) {
                        Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Theme.ink.opacity(0.88), in: Circle())
                            .overlay { Circle().strokeBorder(.white.opacity(0.55)).allowsHitTesting(false) }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L.text(playback.playing ? "preview.pause" : "preview.play"))
                    .accessibilityIdentifier(id)
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(L.clock(playback.time) + " / " + L.clock(total))
                        .font(.caption2.monospacedDigit().bold()).foregroundStyle(.white)
                        .padding(6).background(Theme.ink.opacity(0.90), in: RoundedRectangle(cornerRadius: 7))
                        .padding(8).allowsHitTesting(false).accessibilityIdentifier(id + ".time")
                }
                .clipped()
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            HStack(spacing: 6) {
                Text(title).font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
                trailing().font(.caption2).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10).frame(minHeight: 36)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18)).card()
    }

    private func still(_ image: UIImage, size: CGSize, canvas: CGSize, cover: Bool) -> some View {
        let region = crop.rect(in: size)
        let destination = Framing.rect(region.size, on: canvas, cover: cover)
        let zoom = destination.width / max(1, region.width)
        return Image(uiImage: image).resizable()
            .frame(width: size.width * zoom, height: size.height * zoom)
            .offset(x: (size.width / 2 - region.midX) * zoom, y: (size.height / 2 - region.midY) * zoom)
            .frame(width: destination.width, height: destination.height).clipped()
    }

    private var background: Color {
        switch fill {
        case .charcoal, .blur: return Theme.ink
        case .cream: return Theme.yellow
        case .black: return .black
        }
    }
}
