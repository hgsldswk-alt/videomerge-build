import AVFoundation
import SwiftUI
import UIKit

@MainActor
struct ResultView: View {
    @ObservedObject var model: VideoModel
    let result: MediaResult
    let share: () -> Void
    let repeatMerge: () -> Void
    @StateObject private var playback = Playback()
    @State private var poster: UIImage?

    var body: some View {
        VStack(spacing: 0) {
            Header(title: "result.title", back: model.home)
            ScrollView {
                VStack(spacing: 12) {
                    summary
                    preview
                    details
                    HStack {
                        Text(L.text("result.date")).font(.footnote).foregroundStyle(Theme.muted)
                        Spacer()
                        Text(result.capture.formatted(date: .abbreviated, time: .omitted)).font(.footnote.weight(.semibold))
                    }.padding(12).card()
                    VStack(spacing: 8) {
                        PrimaryButton(title: result.saved ? "result.saved" : model.saving ? "result.saving" : "result.save",
                                      icon: result.saved ? "checkmark" : "square.and.arrow.down", id: "result.save",
                                      enabled: !model.saving && !result.saved, action: model.saveToPhotos)
                        PrimaryButton(title: "result.share", icon: "square.and.arrow.up", id: "result.share",
                                      secondary: true, enabled: !model.saving, action: share)
                        if Launch.storeURL != nil {
                            Toggle(L.text("result.includeLink"), isOn: $model.includeStoreLink)
                                .font(.footnote).padding(.horizontal, 3).accessibilityIdentifier("result.link")
                                .onChange(of: model.includeStoreLink) { _, _ in model.persistPreferences() }
                        }
                    }
                    IconTile(title: "result.repeat", icon: "plus", color: Theme.peach, id: "result.repeat", centered: true, action: repeatMerge)
                        .disabled(model.saving)
                }
                .padding(.horizontal, 16).padding(.bottom, 14)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }.accessibilityIdentifier("result.scroll")
        }
        .task(id: result.id) {
            guard let url = model.path(result) else { return }
            let asset = AVURLAsset(url: url)
            playback.install(AVPlayerItem(asset: asset), showVideo: false)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.maximumSize = CGSize(width: 840, height: 840)
            if let image = try? await generator.image(at: Timeline.time(result.duration * 0.72)), !Task.isCancelled {
                poster = UIImage(cgImage: image.image)
            }
        }
        .onDisappear { playback.install(nil) }
    }

    private var summary: some View {
        HStack(spacing: 11) {
            Image(systemName: "checkmark").font(.headline.bold()).frame(width: 44, height: 44)
                .background(Theme.yellow, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(result.name).font(.headline.bold()).accessibilityIdentifier("result.name")
                Text(L.format("result.merged", result.sources.count)).font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(14).card(fill: Theme.cream)
    }

    private var preview: some View {
        let canvas = CGSize(width: result.width, height: result.height)
        return PreviewCard(
            playback: playback, thumbnail: poster, thumbnailSize: canvas, canvas: canvas, fill: .charcoal,
            total: result.duration, title: L.text("result.preview"), id: "result.play", play: {
                if playback.playing { playback.pause() }
                else if playback.ready { playback.play(total: result.duration) }
            }
        ) {
            Text(L.format("result.codec", result.fps))
        }
    }

    private var details: some View {
        HStack(spacing: 0) {
            stat("result.duration", value: L.clock(result.duration), id: "result.duration")
            Divider().frame(height: 34)
            stat("result.resolution", value: "\(result.width) × \(result.height)", id: "result.resolution")
            Divider().frame(height: 34)
            stat("result.size", value: L.mb(result.bytes) + " MB", id: "result.size")
        }.padding(.vertical, 12).padding(.horizontal, 4).card()
    }

    private func stat(_ title: String, value: String, id: String) -> some View {
        VStack(spacing: 4) {
            Text(L.text(title)).font(.caption2).foregroundStyle(Theme.muted)
            Text(value).font(.system(.callout, design: .rounded).weight(.heavy))
                .monospacedDigit().minimumScaleFactor(0.68).lineLimit(1).accessibilityIdentifier(id)
        }.padding(.horizontal, 3).frame(maxWidth: .infinity)
    }
}
