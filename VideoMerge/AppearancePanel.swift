import SwiftUI

@MainActor
struct AppearancePanel: View {
    @ObservedObject var model: VideoModel
    let panel: Panel
    @State private var captionID: UUID?

    var body: some View {
        if let clip = model.selectedClip {
            switch panel {
            case .crop: cropControls(clip)
            case .captions: captionControls(clip)
            case .effects: effectControls(clip)
            default: EmptyView()
            }
        }
    }

    private func cropControls(_ clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                let image = Framing.rect(clip.presentation, on: proxy.size)
                let crop = clip.appearance.crop.rect(in: image.size).offsetBy(dx: image.minX, dy: image.minY)
                ZStack(alignment: .topLeading) {
                    Theme.ink
                    if let thumbnail = clip.thumbnail {
                        Image(uiImage: thumbnail).resizable().frame(width: image.width, height: image.height)
                            .position(x: image.midX, y: image.midY)
                    }
                    Path { path in path.addRect(image); path.addRect(crop) }
                        .fill(.black.opacity(0.6), style: FillStyle(eoFill: true))
                    Rectangle().strokeBorder(.white, lineWidth: 2)
                        .frame(width: crop.width, height: crop.height).position(x: crop.midX, y: crop.midY)
                }
            }.frame(height: 185).clipShape(RoundedRectangle(cornerRadius: 14)).accessibilityHidden(true)
            VStack(spacing: 10) {
                ForEach(CropEdge.allCases, id: \.self) { edge in
                    let maximum = max(0.001, 0.9 - clip.appearance.crop[edge.opposite])
                    percentage("crop." + edge.rawValue, value: Binding(
                        get: { clip.appearance.crop[edge] },
                        set: { value in model.editAppearance(clip.id) { $0.crop.set(edge, to: value) } }
                    ), range: 0...maximum)
                }
            }.padding(12).card()
            PrimaryButton(title: "crop.reset", icon: "arrow.counterclockwise", id: "crop.reset", secondary: true) {
                model.editAppearance(clip.id) { $0.crop = ClipCrop() }
            }
        }
    }

    private func captionControls(_ clip: Clip) -> some View {
        let current = clip.appearance.captions.first { $0.id == captionID } ?? clip.appearance.captions.first
        let sample = current.map { ($0.start + $0.end) / 2 } ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            ClipEditPreview(clip: clip, settings: previewSettings, sample: sample)
            if !clip.appearance.captions.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(clip.appearance.captions.enumerated()), id: \.element.id) { index, caption in
                            option(L.format("caption.entry", index + 1), id: "caption.entry.\(index)", active: caption.id == current?.id) {
                                captionID = caption.id
                            }
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            if let current { captionForm(current, clip: clip) }
            PrimaryButton(title: "caption.add", icon: "plus", id: "caption.add", secondary: true,
                          enabled: clip.appearance.captions.count < ClipCaption.limit) {
                var caption = ClipCaption()
                if let last = clip.appearance.captions.last, last.end <= 0.75 {
                    caption.setTime(last.end, start: true)
                }
                model.editAppearance(clip.id) { $0.captions.append(caption) }
                captionID = caption.id
            }
        }
    }

    private func captionForm(_ caption: ClipCaption, clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(L.text("caption.placeholder"), text: Binding(
                get: { caption.text },
                set: { value in editCaption(caption, clip: clip) { $0.text = String(value.prefix(ClipCaption.characterLimit)) } }
            ), axis: .vertical)
            .lineLimit(1...4).textFieldStyle(.roundedBorder).accessibilityIdentifier("caption.text")
            HStack {
                Text(L.text("caption.position")).font(.caption.bold())
                Spacer()
                Picker(L.text("caption.position"), selection: Binding(
                    get: { caption.position }, set: { value in editCaption(caption, clip: clip) { $0.position = value } }
                )) {
                    ForEach(CaptionPosition.allCases, id: \.self) { Text(L.text($0.key)).tag($0) }
                }.accessibilityIdentifier("caption.position")
            }
            HStack {
                Text(L.text("caption.animation")).font(.caption.bold())
                Spacer()
                Picker(L.text("caption.animation"), selection: Binding(
                    get: { caption.motion }, set: { value in editCaption(caption, clip: clip) { $0.motion = value } }
                )) {
                    ForEach(CaptionMotion.allCases, id: \.self) { Text(L.text($0.key)).tag($0) }
                }.accessibilityIdentifier("caption.animation")
            }
            captionTime(caption, clip: clip, start: true)
            captionTime(caption, clip: clip, start: false)
            Button(role: .destructive) {
                model.editAppearance(clip.id) { $0.captions.removeAll { $0.id == caption.id } }
                captionID = nil
            } label: {
                Label(L.text("caption.remove"), systemImage: "trash").font(.subheadline).frame(minHeight: 44)
            }.accessibilityIdentifier("caption.remove")
        }.padding(12).card()
    }

    private func captionTime(_ caption: ClipCaption, clip: Clip, start: Bool) -> some View {
        let key = start ? "caption.start" : "caption.end"
        let value = start ? caption.start : caption.end
        let range = start ? 0...max(0.001, caption.end - 0.02) : min(0.999, caption.start + 0.02)...1
        return VStack(spacing: 2) {
            HStack {
                Text(L.text(key)).font(.caption.bold())
                Spacer()
                Text(L.format("caption.seconds", value * clip.playDuration))
                    .font(.caption.monospacedDigit())
            }
            Slider(value: Binding(get: { value }, set: { fraction in
                editCaption(caption, clip: clip) { $0.setTime(fraction, start: start) }
            }), in: range).accessibilityLabel(L.text(key)).accessibilityIdentifier(key)
        }
    }

    private func editCaption(_ caption: ClipCaption, clip: Clip, edit: (inout ClipCaption) -> Void) {
        model.editAppearance(clip.id) { appearance in
            guard let index = appearance.captions.firstIndex(where: { $0.id == caption.id }) else { return }
            edit(&appearance.captions[index])
        }
    }

    private func effectControls(_ clip: Clip) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ClipEditPreview(clip: clip, settings: previewSettings, sample: 0.3)
            VStack(alignment: .leading, spacing: 10) {
                Text(L.text("filter.title")).font(.headline)
                choices {
                    ForEach(ClipFilter.allCases, id: \.self) { filter in
                        option(L.text(filter.key), id: filter.key, active: clip.appearance.filter == filter) {
                            model.editAppearance(clip.id) { $0.filter = filter }
                        }
                    }
                }
                Text(L.text("overlay.title")).font(.headline)
                choices {
                    ForEach(ClipOverlay.allCases, id: \.self) { overlay in
                        option(L.text(overlay.key), id: overlay.key, active: clip.appearance.overlay == overlay) {
                            model.editAppearance(clip.id) { $0.overlay = overlay }
                        }
                    }
                }
                percentage("effects.intensity", value: Binding(
                    get: { clip.appearance.intensity },
                    set: { value in model.editAppearance(clip.id) { $0.intensity = value } }
                ))
            }.padding(12).card()
        }
    }

    private var previewSettings: MergeSettings {
        var settings = model.settings
        settings.ratio = Ratio.resolve(settings.ratio, sizes: model.clips.map(\.croppedPresentation))
        return settings
    }

    private func choices<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6, content: content)
    }

    private func option(_ title: String, id: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.caption.bold()).multilineTextAlignment(.center)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 44)
                .background(active ? Theme.peach : Theme.stone, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(.plain).accessibilityIdentifier(id).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func percentage(_ key: String, value: Binding<Double>, range: ClosedRange<Double> = 0...1) -> some View {
        let formatted = value.wrappedValue.formatted(.percent.precision(.fractionLength(0)))
        return VStack(spacing: 2) {
            HStack {
                Text(L.text(key)).font(.caption.bold())
                Spacer()
                Text(formatted).font(.caption.monospacedDigit()).accessibilityIdentifier(key + ".value")
            }
            Slider(value: value, in: range)
                .accessibilityLabel(L.text(key)).accessibilityValue(formatted).accessibilityIdentifier(key)
        }
    }
}

@MainActor
private struct ClipEditPreview: View {
    let clip: Clip
    let settings: MergeSettings
    let sample: Double
    @StateObject private var playback = Playback()
    @State private var previewIssue = false

    var body: some View {
        let plan = MergePlan(clips: [clip], settings: settings, junctions: [:], music: nil)
        VStack(spacing: 8) {
            PreviewCard(playback: playback, thumbnail: clip.thumbnail, thumbnailSize: clip.presentation,
                        canvas: plan.canvas, fill: settings.fill, total: clip.playDuration, title: clip.name,
                        id: "appearance.preview", play: {
                            if playback.playing { playback.pause() }
                            else if playback.ready { playback.seek(0); playback.play(total: clip.playDuration) }
                        }, crop: clip.appearance.crop, mode: settings.canvasMode) { EmptyView() }
            if previewIssue { InlineIssue(key: "error.preview") { previewIssue = false } }
        }
        .task(id: Revision(id: clip.id, appearance: clip.appearance, settings: settings, sample: sample)) {
            do {
                try await Task.sleep(for: .milliseconds(180))
                let composition = try await Merger.compose(plan, preview: true)
                try Task.checkCancellation()
                playback.install(composition.playerItem(), seek: sample * clip.playDuration)
                previewIssue = false
            } catch {
                if !Task.isCancelled { previewIssue = true }
            }
        }
        .onDisappear { playback.install(nil) }
    }

    private struct Revision: Equatable {
        let id: UUID
        let appearance: ClipAppearance
        let settings: MergeSettings
        let sample: Double
    }
}
