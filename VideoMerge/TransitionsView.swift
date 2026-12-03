import AVFoundation
import SwiftUI

@MainActor
struct TransitionsView: View {
    @ObservedObject var model: VideoModel
    let close: () -> Void
    @State private var previewedJoin: Junction?
    private let thumbnailHeight: CGFloat = 104

    var body: some View {
        let clips = model.clips
        let pairs = zip(clips, clips.dropFirst()).map { Join(first: $0.0, second: $0.1) }
        VStack(spacing: 0) {
            Header(title: "transition.title", back: close, backID: "panel.transitions.back")
            ScrollView {
                LazyVStack(spacing: 20) {
                    if pairs.isEmpty {
                        empty
                    } else {
                        applyToAll(pairs)
                        ForEach(Array(pairs.enumerated()), id: \.element.id) { index, pair in
                            joinCard(pair, index: index)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .foregroundStyle(Theme.ink).tint(Theme.redInk)
    }

    private struct Join: Identifiable {
        let first: Clip
        let second: Clip
        var id: Junction { Junction(first.id, second.id) }
    }

    private func selection(_ join: Join) -> Transition {
        model.junctions[join.id] ?? model.settings.transition
    }

    private func applyToAll(_ joins: [Join]) -> some View {
        let selections = Set(joins.map(selection))
        let common = selections.count == 1 ? selections.first : nil
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IconMark(icon: "square.stack", color: Theme.cream)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.text("transition.default")).font(.subheadline.bold())
                    if common == nil {
                        Text(L.text("transition.mixed")).font(.caption).foregroundStyle(Theme.muted)
                    }
                }
            }
            HStack(spacing: 8) {
                ForEach(Transition.allCases, id: \.self) { transition in
                    option(transition, selected: common == transition, id: transition.key) {
                        model.settings.transition = transition
                        model.junctions = [:]
                        model.persistPreferences()
                    }
                }
            }
        }
        .padding(12).card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("transition.default")
    }

    private func joinCard(_ join: Join, index: Int) -> some View {
        let current = selection(join)
        let showingPreview = previewedJoin == join.id
        return VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                clipThumbnail(join.first, number: index + 1)
                Button {
                    previewedJoin = showingPreview ? nil : join.id
                } label: {
                    VStack(spacing: 5) {
                        IconMark(icon: current.symbol, color: current.tint, size: 34)
                        Image(systemName: showingPreview ? "xmark" : "play.fill")
                            .font(.caption2.bold()).foregroundStyle(Theme.redInk)
                    }
                    .frame(width: 52, height: thumbnailHeight).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L.text(showingPreview ? "common.close" : "preview.play"))
                .accessibilityIdentifier("transition.\(index).preview")
                clipThumbnail(join.second, number: index + 2)
            }

            HStack(spacing: 8) {
                ForEach(Transition.allCases, id: \.self) { transition in
                    option(transition, selected: current == transition, id: "transition.\(index)." + transition.rawValue) {
                        model.junctions[join.id] = transition
                    }
                }
            }

            if showingPreview {
                JunctionPreview(plan: previewPlan(join, transition: current), index: index)
            }
        }
        .padding(14).card()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("transition.\(index)")
    }

    private func option(_ transition: Transition, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                IconMark(icon: transition.symbol, color: transition.tint, size: 28)
                Text(L.text(transition.key)).font(.caption.weight(.semibold))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(Theme.redInk)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(selected ? Theme.peach.opacity(0.42) : Theme.paper, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func clipThumbnail(_ clip: Clip, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                ZStack {
                    Theme.stone
                    if let thumbnail = clip.thumbnail {
                        Image(uiImage: thumbnail).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    } else if let index = FixtureVideo.images.indices.first(where: { clip.identity == "fixture-\($0)" }) {
                        Image(FixtureVideo.images[index]).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    } else {
                        Image(systemName: "film").font(.title2).foregroundStyle(Theme.muted)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .frame(height: thumbnailHeight).accessibilityHidden(true)
            HStack(spacing: 5) {
                StatusPill(title: String(number))
                Text(clip.name).font(.caption.weight(.semibold)).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image("FilmJoin").resizable().scaledToFit().frame(maxWidth: 180).accessibilityHidden(true)
            Text(L.text("transition.empty")).font(.subheadline).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
            PrimaryButton(title: "common.back", icon: "arrow.left", id: "transition.empty.back", action: close)
        }
        .padding(16).frame(maxWidth: .infinity).card()
    }

    private func previewPlan(_ join: Join, transition: Transition) -> MergePlan {
        var first = join.first
        var second = join.second
        first.trim.setStart(max(first.trim.start, first.trim.end - 0.85 * first.speed))
        second.trim.setEnd(min(second.trim.end, second.trim.start + 0.85 * second.speed), limit: second.trim.end)
        first.muted = true
        second.muted = true
        var settings = model.settings
        settings.transition = transition
        settings.ratio = Ratio.resolve(settings.ratio, sizes: model.clips.map(\.presentation))
        return MergePlan(clips: [first, second], settings: settings, junctions: [:], music: nil)
    }
}

private extension Transition {
    var symbol: String {
        switch self {
        case .cut: return "arrow.right"
        case .fade: return "square.on.square"
        }
    }

    var tint: Color {
        switch self {
        case .cut: return Theme.cream
        case .fade: return Theme.peach
        }
    }
}

@MainActor
private struct JunctionPreview: View {
    let plan: MergePlan
    let index: Int
    @StateObject private var playback = Playback()
    @State private var failed = false

    var body: some View {
        let total = plan.timeline.duration.seconds
        Group {
            if failed {
                Text(L.text("error.preview")).font(.footnote).foregroundStyle(Theme.redInk)
            } else {
                PreviewCard(playback: playback, thumbnail: plan.clips.first?.thumbnail,
                            thumbnailSize: plan.clips.first?.presentation, canvas: plan.canvas,
                            fill: plan.settings.fill, total: total, title: L.text("preview.title"),
                            id: "transition.\(index).play", play: {
                    if playback.playing { playback.pause() }
                    else if playback.ready { playback.play(total: total) }
                }, crop: plan.clips.first?.appearance.crop ?? .init(), mode: plan.settings.canvasMode) {
                    if !playback.ready { ProgressView().controlSize(.small) }
                }
            }
        }
        .task(id: plan.settings.transition) {
            failed = false
            playback.install(nil)
            do {
                let composition = try await Merger.compose(plan, preview: true)
                try Task.checkCancellation()
                playback.install(composition.playerItem())
                playback.play(total: total)
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .onDisappear { playback.install(nil) }
    }
}
