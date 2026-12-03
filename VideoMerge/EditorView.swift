import AVFoundation
import SwiftUI

@MainActor
struct EditorView: View {
    @ObservedObject var model: VideoModel
    @StateObject private var playback = Playback()
    @State private var timelineKey = ""
    @State private var pendingPlay = false
    @State private var building = false
    @State private var previewIssue = false
    @State private var trimSeek: Double?
    let addPhotos: () -> Void
    let addFiles: () -> Void
    let panel: (Panel) -> Void
    let transitions: () -> Void
    let record: () -> Void

    var body: some View {
        let plan = model.plan
        VStack(spacing: 0) {
            Header(title: "editor.title", back: model.home, detail: L.format("editor.count", model.slots.count))
            ScrollView {
                VStack(spacing: 12) {
                    preview(plan)
                    clipCard
                    ratioCard
                    tools
                    if plan.clips.contains(where: \.hdr) {
                        Text(L.text("editor.hdr")).font(.caption).foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if previewIssue {
                        InlineIssue(key: "error.preview") { previewIssue = false }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("editor.scroll")
            exportBar(plan)
        }
        .task(id: previewKey + (model.work == nil ? ":idle" : ":busy")) { await preparePreview() }
        .onChange(of: model.selected) { _, _ in
            trimSeek = nil
            selectPreview()
        }
        .onChange(of: model.work != nil) { _, busy in if busy { playback.pause() } }
        .onDisappear { playback.install(nil) }
    }

    private func preview(_ plan: MergePlan) -> some View {
        let ratio = Ratio.resolve(model.settings.ratio, sizes: model.clips.map(\.croppedPresentation))
        let selectedTitle = model.selectedClip.flatMap { clip in
            model.slots.firstIndex(where: { $0.id == clip.id }).map { L.format("editor.previewClip", $0 + 1, clip.name) }
        }
        return PreviewCard(
            playback: playback, thumbnail: model.selectedClip?.thumbnail, thumbnailSize: model.selectedClip?.presentation,
            canvas: plan.canvas, fill: model.settings.fill, total: plan.timeline.duration.seconds,
            title: selectedTitle ?? L.text("preview.title"),
            id: "editor.preview", play: play, crop: model.selectedClip?.appearance.crop ?? .init(),
            mode: model.settings.canvasMode
        ) {
            Menu {
                ForEach(Fill.allCases, id: \.self) { fill in
                    Button {
                        model.settings.fill = fill
                        model.settings.canvasMode = .fit
                        model.persistPreferences()
                    } label: {
                        if model.settings.fill == fill && model.settings.canvasMode == .fit {
                            Label(L.text(fill.key), systemImage: "checkmark")
                        }
                        else { Text(L.text(fill.key)) }
                    }
                    .accessibilityIdentifier("fill." + fill.rawValue)
                }
                Button(L.text("output.title")) { panel(.output) }.accessibilityIdentifier("editor.output")
            } label: {
                HStack(spacing: 4) {
                    let fillKey = model.settings.canvasMode == .cover ? CanvasMode.cover.key : model.settings.fill.key
                    Text(ratio.label + " · " + L.text(fillKey))
                    Image(systemName: "chevron.down")
                }
                .padding(5).background(Theme.stone, in: RoundedRectangle(cornerRadius: 6))
                .frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("editor.fill")
        }
    }

    private var clipCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L.text("editor.order")).font(.headline)
                    Text(L.text("editor.drag")).font(.caption2).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                sortMenu
                Menu {
                    Button(L.text("home.media"), action: addPhotos).accessibilityIdentifier("editor.add.photos")
                    Button(L.text("home.files"), action: addFiles).accessibilityIdentifier("editor.add.files")
                    Button(L.text("camera.title"), action: record).accessibilityIdentifier("editor.add.camera")
                } label: {
                    Image(systemName: "plus").font(.body.bold()).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .disabled(model.slots.count >= VideoModel.maxClips)
                .accessibilityLabel(L.text("editor.add")).accessibilityIdentifier("editor.add")
            }
            GeometryReader { proxy in
                let width = max(74, (proxy.size.width - 12) / 3)
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(model.slots.enumerated()), id: \.element.id) { index, slot in
                            clipTile(slot, index: index).frame(width: width)
                        }
                    }.padding(2)
                }
                .scrollIndicators(.hidden).accessibilityIdentifier("editor.timeline")
            }.frame(height: 99)
            if let clip = model.selectedClip {
                Divider()
                if clip.isStill {
                    HStack {
                        Text(L.text("photo.duration")).font(.caption.bold())
                        Spacer()
                        Text(L.clock(clip.playDuration)).font(.caption.monospacedDigit())
                            .accessibilityIdentifier("photo.duration.value")
                    }
                    Slider(value: Binding(get: { clip.trim.end }, set: { model.trim($0, start: false) }),
                           in: 1...max(1.001, min(PhotoClip.maximumSeconds, clip.duration)), step: 1)
                        .accessibilityLabel(L.text("photo.duration")).accessibilityIdentifier("photo.duration")
                } else {
                    TrimControl(clip: clip) { value, start in
                        playback.pause()
                        model.trim(value, start: start)
                        trimSeek = start ? 0 : max(0, (model.selectedClip?.trim.duration ?? 0) - 0.06)
                        selectPreview()
                    }
                }
                appearanceTools
            }
            if model.slots.count < 2 {
                Text(L.text("editor.minimum")).font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .padding(10).card()
    }

    private var appearanceTools: some View {
        HStack(spacing: 6) {
            appearanceTool("crop.title", icon: "crop", color: Theme.peach, panel: .crop)
            appearanceTool("caption.title", icon: "captions.bubble", color: Theme.cream, panel: .captions)
            appearanceTool("effects.title", icon: "camera.filters", color: Theme.stone, panel: .effects)
        }
    }

    private func appearanceTool(_ title: String, icon: String, color: Color, panel destination: Panel) -> some View {
        IconTile(title: title, icon: icon, color: color, id: "editor." + destination.rawValue, compact: true) {
            playback.pause()
            trimSeek = nil
            pendingPlay = false
            panel(destination)
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach([ClipOrder.selection, .recorded], id: \.self) { order in
                Button(L.text(order.key)) { model.sort(order) }.accessibilityIdentifier(order.key)
            }
        } label: {
            HStack(spacing: 3) {
                StatusPill(title: L.text(model.order.key), color: Theme.stone)
                Image(systemName: "chevron.down").font(.caption2)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("editor.sort")
    }

    private func clipTile(_ slot: ClipSlot, index: Int) -> some View {
        let selected = model.selected == slot.id
        return VStack(alignment: .leading, spacing: 1) {
            Button {
                if slot.clip == nil && slot.source.canRetry { model.retry(slot.id) }
                else { model.selected = slot.id }
            } label: {
                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        Theme.ink
                        if let image = slot.clip?.thumbnail {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: proxy.size.width, height: proxy.size.height).clipped()
                        } else {
                            Image(systemName: slot.issue == nil ? "film" : "exclamationmark.circle")
                                .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        if slot.clip?.isStill == true {
                            Image(systemName: "photo").font(.caption2).foregroundStyle(.white)
                                .padding(4).background(Theme.ink, in: RoundedRectangle(cornerRadius: 4))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(3)
                        }
                        Text(String(index + 1)).font(.caption2.monospacedDigit().bold()).foregroundStyle(.white)
                            .padding(.horizontal, 4).background(Theme.ink, in: RoundedRectangle(cornerRadius: 4))
                            .padding(3)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                }.frame(height: 49)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(slot.clip?.name ?? slot.source.name ?? L.format("editor.slot", index + 1))
            .accessibilityValue(slot.issue.map(L.text) ?? L.clock(slot.clip?.trim.duration ?? 0))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("clip.\(index)")
            .accessibilityAction(named: Text(L.text("editor.moveUp"))) { model.move(slot.id, to: index - 1) }
            .accessibilityAction(named: Text(L.text("editor.moveDown"))) { model.move(slot.id, to: index + 1) }
            .draggable(slot.id.uuidString)
            HStack(spacing: 2) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(slot.clip?.name ?? slot.source.name ?? L.format("editor.slot", index + 1))
                        .font(.caption2.bold()).lineLimit(1)
                    Text(slot.issue.map(L.text) ?? (slot.clip.map { L.clock($0.playDuration) + ($0.speed == 1 ? "" : " · " + L.text("editor.speed." + Self.speedKey($0.speed))) } ?? L.text("editor.retry")))
                        .font(.caption2.monospacedDigit()).lineLimit(1)
                        .foregroundStyle(slot.issue == nil ? Theme.muted : Theme.redInk)
                        .accessibilityIdentifier("clip.duration.\(index)")
                }
                Spacer(minLength: 0)
                Menu {
                    if slot.clip == nil && slot.source.canRetry {
                        Button(L.text("editor.retry")) { model.retry(slot.id) }
                            .accessibilityIdentifier("clip.retry.\(index)")
                    }
                    Button(L.text("editor.moveUp")) { model.move(slot.id, to: index - 1) }
                        .disabled(index == 0).accessibilityIdentifier("clip.up.\(index)")
                    Button(L.text("editor.moveDown")) { model.move(slot.id, to: index + 1) }
                        .disabled(index + 1 >= model.slots.count).accessibilityIdentifier("clip.down.\(index)")
                    Button(L.text("editor.remove"), role: .destructive) { model.remove(slot.id) }
                        .accessibilityIdentifier("clip.remove.\(index)")
                } label: {
                    Image(systemName: "ellipsis").font(.caption.bold())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L.text("editor.clipActions")).accessibilityIdentifier("clip.actions.\(index)")
            }
            .frame(height: 39)
        }
        .padding(3)
        .background(selected ? Theme.peach.opacity(0.46) : .white, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: selected ? 2 : 1)
                .allowsHitTesting(false)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let item = items.first, let id = UUID(uuidString: item),
                  model.slots.contains(where: { $0.id == id }) else { return false }
            model.move(id, to: index)
            return true
        }
    }

    private var ratioCard: some View {
        let resolved = Ratio.resolve(model.settings.ratio, sizes: model.clips.map(\.croppedPresentation))
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L.text("ratio.title")).font(.headline)
                Spacer()
                if model.settings.ratio == .auto {
                    Text(L.format("ratio.resolved", resolved.label)).font(.caption).foregroundStyle(Theme.muted)
                }
            }
            HStack(spacing: 4) {
                ForEach(Ratio.allCases, id: \.self) { ratio in
                    let active = model.settings.ratio == ratio
                    Button { model.settings.ratio = ratio; model.persistPreferences() } label: {
                        Text(ratio == .auto ? L.text(ratio.label) : ratio.label)
                            .font(.caption.bold()).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(active ? Theme.redInk : Theme.ink)
                            .background(active ? .white : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8).strokeBorder(active ? Theme.accent : .clear)
                                    .allowsHitTesting(false)
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier("ratio." + ratio.rawValue)
                }
            }.padding(3).background(Theme.stone, in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 6) {
                ForEach(CanvasMode.allCases, id: \.self) { mode in
                    let active = model.settings.canvasMode == mode
                    Button {
                        model.settings.canvasMode = mode
                        model.persistPreferences()
                    } label: {
                        Label(L.text(mode.key), systemImage: mode == .fit ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(active ? Theme.redInk : Theme.ink)
                            .background(active ? Theme.peach : Theme.stone, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier(mode.key)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }.padding(10).card()
    }

    private var tools: some View {
        HStack(spacing: 6) {
            let muted = model.selectedClip?.muted == true
            IconTile(title: muted ? "editor.muted" : "editor.original", icon: muted ? "speaker.slash" : "speaker.wave.2",
                     color: Theme.stone, id: "editor.mute", compact: true, action: model.toggleMute)
                .disabled(model.selectedClip == nil || model.selectedClip?.isStill == true)
            let speed = model.selectedClip?.speed ?? 1
            let speedTitle = "editor.speed." + Self.speedKey(speed)
            IconTile(title: speedTitle, icon: speed < 1 ? "tortoise" : (speed > 1 ? "hare" : "gauge.medium"),
                     color: Theme.cream, id: "editor.speed", compact: true, action: model.cycleSpeed)
                .disabled(model.selectedClip == nil || model.selectedClip?.isStill == true)
            IconTile(title: "transition.title", icon: "square.on.square", color: Theme.cream,
                     id: "editor.transition", compact: true) {
                playback.pause()
                pendingPlay = false
                transitions()
            }
            IconTile(title: "music.title", icon: "music.note", color: Theme.peach,
                     id: "editor.music", compact: true) { panel(.music) }
        }
    }

    static func speedKey(_ speed: Double) -> String {
        speed == 0.5 ? "slow" : speed == 1.5 ? "fast" : speed == 2 ? "double" : "normal"
    }

    private func exportBar(_ plan: MergePlan) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(L.format("editor.total", L.clock(plan.timeline.duration.seconds)))
                    .accessibilityIdentifier("editor.duration")
                Spacer()
                Text(L.format("editor.estimate", L.mb(plan.estimate.low), L.mb(plan.estimate.high)))
                    .accessibilityIdentifier("editor.estimate")
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            PrimaryButton(title: "editor.merge", icon: "square.stack", id: "editor.merge",
                          enabled: model.ready, action: model.merge)
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 5)
        .frame(maxWidth: 560).frame(maxWidth: .infinity).background(Theme.paper)
    }

    private var previewKey: String {
        let plan = model.plan
        let ranges = plan.clips.map {
            "\($0.id):\($0.trim.start):\($0.trim.end):\($0.muted):\($0.speed):\($0.appearance.hashValue)"
        }.joined(separator: "|")
        let joins = zip(plan.clips, plan.clips.dropFirst())
            .map { plan.junctions[Junction($0.id, $1.id)]?.rawValue ?? plan.settings.transition.rawValue }.joined()
        let music = plan.music.map { "\($0.url):\($0.originalVolume):\($0.musicVolume):\($0.loop)" } ?? ""
        return ranges + joins + plan.settings.code + String(plan.fps) + String(plan.settings.quality.rawValue) + music
    }

    private func preparePreview() async {
        guard !model.clips.isEmpty, model.work == nil else {
            building = false
            pendingPlay = false
            playback.install(nil)
            return
        }
        building = true
        let key = previewKey
        let plan = model.plan
        playback.install(nil, seek: selectedTime())
        do {
            try await Task.sleep(for: .milliseconds(160))
            let composition = try await Merger.compose(plan, preview: true)
            try Task.checkCancellation()
            guard key == previewKey, model.work == nil else { return }
            timelineKey = key
            previewIssue = false
            playback.install(composition.playerItem(), seek: selectedTime())
            building = false
            if pendingPlay {
                pendingPlay = false
                playback.play(total: plan.timeline.duration.seconds)
            }
        } catch {
            if !Task.isCancelled {
                building = false
                pendingPlay = false
                previewIssue = true
            }
        }
    }

    private func selectedTime() -> Double {
        let plan = model.plan
        guard let index = plan.clips.firstIndex(where: { $0.id == model.selected }) else { return 0 }
        let segment = plan.timeline.segments[index]
        return segment.start.seconds + (trimSeek ?? segment.incoming.seconds)
    }

    private func selectPreview() {
        playback.pause()
        playback.seek(selectedTime())
    }

    private func play() {
        if playback.playing { playback.pause(); return }
        guard !model.clips.isEmpty else { return }
        if playback.ready, timelineKey == previewKey {
            playback.play(total: model.plan.timeline.duration.seconds)
        } else {
            pendingPlay = true
            if !building { Task { await preparePreview() } }
        }
    }
}

private struct TrimControl: View {
    let clip: Clip
    let trim: (Double, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Label(L.format("editor.trim", clip.name), systemImage: "scissors")
                    .font(.caption.bold()).foregroundStyle(Theme.redInk).lineLimit(1)
                Spacer(minLength: 4)
                Text(L.clock(clip.trim.start) + " – " + L.clock(clip.trim.end)).font(.caption2.monospacedDigit().bold())
                    .accessibilityIdentifier("trim.range")
            }
            GeometryReader { proxy in
                let width = max(1, proxy.size.width - 44)
                let left = 22 + width * clip.trim.start / clip.duration
                let right = 22 + width * clip.trim.end / clip.duration
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.stone).frame(width: width, height: 5).offset(x: 22)
                    Capsule().fill(Theme.accent).frame(width: right - left, height: 5).offset(x: left)
                    grip(start: true, x: left, width: width)
                    grip(start: false, x: right, width: width)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .coordinateSpace(name: "trim")
            }
            .frame(height: 44)
        }
    }

    private func grip(start: Bool, x: CGFloat, width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4).fill(Theme.redInk)
            .frame(width: 8, height: 22).frame(width: 44, height: 44)
            .contentShape(Rectangle()).offset(x: x - 22)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trim")).onChanged { gesture in
                trim(Double((gesture.location.x - 22) / width) * clip.duration, start)
            })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L.text(start ? "trim.start" : "trim.end"))
            .accessibilityValue(L.clock(start ? clip.trim.start : clip.trim.end))
            .accessibilityIdentifier(start ? "trim.start" : "trim.end")
            .accessibilityAdjustableAction { direction in
                let old = start ? clip.trim.start : clip.trim.end
                switch direction {
                case .increment: trim(old + 0.25, start)
                case .decrement: trim(old - 0.25, start)
                @unknown default: break
                }
            }
    }
}
