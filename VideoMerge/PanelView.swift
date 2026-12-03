import SwiftUI
import UIKit

enum Panel: String, Identifiable {
    case settings, code, music, output, history, seed, projects, crop, captions, effects
    var id: String { rawValue }

    var key: String {
        switch self {
        case .settings: return "settings.title"
        case .code: return "code.title"
        case .music: return "music.title"
        case .output: return "output.title"
        case .history: return "history.title"
        case .seed: return "home.media"
        case .projects: return "draft.title"
        case .crop: return "crop.title"
        case .captions: return "caption.title"
        case .effects: return "effects.title"
        }
    }
}

@MainActor
struct PanelView: View {
    @ObservedObject var model: VideoModel
    let panel: Panel
    let close: () -> Void
    let navigate: (Panel) -> Void
    let musicPicker: () -> Void
    let share: ([Any]) -> Void
    let review: () -> Void
    let milestone: (Int) -> Void
    let seed: ([Int]) -> Void
    @State private var code = ""
    @FocusState private var editingCode: Bool
    @State private var chosen: [Int] = []
    @State private var confirmHistory = false

    var body: some View {
        VStack(spacing: 0) {
            Header(title: panel.key, back: close, backID: "panel.\(panel.id).back")
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch panel {
                    case .settings: settings
                    case .code: codeForm
                    case .music: music
                    case .output: output
                    case .history: history
                    case .seed: fixtures
                    case .projects: DraftList(model: model, close: close)
                    case .crop, .captions, .effects: AppearancePanel(model: model, panel: panel)
                    }
                }.padding(16).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }.scrollDismissesKeyboard(.interactively)
        }
        .background(Theme.paper.ignoresSafeArea())
        .foregroundStyle(Theme.ink).tint(Theme.redInk)
        .onAppear {
            if Launch.seeded, panel == .code { code = ProcessInfo.processInfo.environment["VIDEO_MERGE_CODE"] ?? "" }
        }
    }

    private var settings: some View {
        VStack(spacing: 10) {
            Toggle(L.text("settings.remember"), isOn: $model.rememberSettings)
                .padding(12).card().accessibilityIdentifier("settings.remember")
                .onChange(of: model.rememberSettings) { _, _ in model.persistPreferences() }
            IconTile(title: "output.title", icon: "slider.horizontal.3", color: Theme.cream, id: "settings.output") { navigate(.output) }
            IconTile(title: "code.title", icon: "square.and.arrow.down", color: Theme.cream, id: "settings.code") { navigate(.code) }
            IconTile(title: "code.share", icon: "square.and.arrow.up", color: Theme.peach, id: "settings.shareCode") {
                share([model.settings.code])
            }
            if model.canUndoPreset {
                IconTile(title: "code.undo", icon: "arrow.uturn.backward", color: Theme.stone, id: "settings.undo", action: model.undoPreset)
            }
            IconTile(title: "history.title", icon: "clock", color: Theme.stone, id: "settings.history") { navigate(.history) }
            IconTile(title: "draft.title", icon: "rectangle.stack", color: Theme.cream, id: "settings.projects") { navigate(.projects) }
            if Launch.storeURL != nil {
                IconTile(title: "settings.review", icon: "star", color: Theme.cream, id: "settings.review", action: review)
            }
            ForEach(model.earnedMilestones, id: \.self) { count in
                Button { milestone(count) } label: {
                    IconRow(icon: "film", color: Theme.cream, title: L.format("milestone.title", count),
                            detail: L.text("milestone.share"), status: "\(count)").padding(.horizontal, 9)
                }.buttonStyle(.plain).card().accessibilityIdentifier("settings.milestone.\(count)")
            }
            Text(L.text("settings.privacy")).font(.footnote).foregroundStyle(Theme.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12).card()
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
            let feedbackAddress: URLComponents? = {
                var components = URLComponents(string: "mailto:2522855586@qq.com")
                components?.queryItems = [URLQueryItem(name: "subject", value: "Video Merge \(version) Feedback")]
                return components
            }()
            if let feedbackAddress, let feedbackURL = feedbackAddress.url {
                let email = feedbackAddress.path
                Link(destination: feedbackURL) {
                    HStack(spacing: 10) {
                        IconMark(icon: "envelope", color: Theme.cream)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L.text("settings.feedback")).font(.subheadline.weight(.semibold))
                            Text(email).font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.feedback")
                .card()
            }
        }
    }

    private var codeForm: some View {
        let proposed = MergeSettings.from(code: code, preserving: model.settings)
        let hasInput = !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            Text(L.text("code.help")).font(.footnote).foregroundStyle(Theme.muted)
            TextField("MERGE1:V,FADE,BLUR", text: $code)
                .font(.body.monospaced()).padding(12).frame(minHeight: 48).card()
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityLabel(L.text("code.field")).accessibilityIdentifier("code.field")
                .focused($editingCode)
                .submitLabel(.done)
                .onSubmit { editingCode = false }
            IconTile(title: "code.paste", icon: "clipboard", color: Theme.cream, id: "code.paste") {
                if let value = UIPasteboard.general.string {
                    code = value
                    editingCode = false
                }
            }
            if let proposed {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L.text("code.settings")).font(.headline)
                    let ratio = proposed.ratio == .auto ? L.text(proposed.ratio.label) : proposed.ratio.label
                    let backdrop = proposed.canvasMode == .cover ? proposed.canvasMode.key : proposed.fill.key
                    Text([ratio, L.text(proposed.transition.key), L.text(backdrop)].joined(separator: " · "))
                        .accessibilityIdentifier("code.preview.details")
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12).card()
            } else if hasInput && !editingCode {
                Label(L.text("error.code"), systemImage: "exclamationmark.circle")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.redInk)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12).card(fill: Theme.peach)
                    .accessibilityIdentifier("issue.message")
            }
            PrimaryButton(title: "code.apply", icon: "checkmark", id: "code.apply", enabled: proposed != nil) {
                guard let proposed else { return }
                model.apply(proposed)
                close()
            }
        }
    }

    private var music: some View {
        VStack(alignment: .leading, spacing: 12) {
            IconTile(title: "music.choose", icon: "folder", color: Theme.peach, id: "music.choose", action: musicPicker)
            if let music = model.music {
                Text(music.name).font(.headline)
                volume("music.original", value: Binding(get: { model.music?.originalVolume ?? 0 },
                                                        set: { model.music?.originalVolume = $0 }))
                volume("music.level", value: Binding(get: { model.music?.musicVolume ?? 0 },
                                                     set: { model.music?.musicVolume = $0 }))
                Toggle(L.text("music.loop"), isOn: Binding(get: { model.music?.loop ?? false },
                                                          set: { model.music?.loop = $0 }))
                    .accessibilityIdentifier("music.loop")
                IconTile(title: "music.remove", icon: "trash", color: Theme.stone,
                         id: "music.remove", action: model.removeMusic)
            } else {
                Text(L.text("music.help")).font(.footnote).foregroundStyle(Theme.muted)
            }
        }.padding(12).card()
    }

    private func volume(_ key: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L.text(key)).font(.footnote.weight(.semibold))
            Slider(value: value, in: 0...1, step: 0.05) { Text(L.text(key)) }
                .accessibilityIdentifier(key)
                .accessibilityValue(value.wrappedValue.formatted(.percent))
        }
    }

    private var output: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(L.text("result.resolution"), selection: $model.settings.quality) {
                ForEach(Quality.allCases, id: \.self) { quality in Text("\(quality.rawValue)p").tag(quality) }
            }.pickerStyle(.segmented).accessibilityIdentifier("output.quality")
            Picker(L.text("output.rate"), selection: $model.settings.frameRate) {
                Text("30 fps").tag(FrameRate.fixed)
                Text(L.text("output.majority")).tag(FrameRate.majority)
            }.pickerStyle(.segmented).accessibilityIdentifier("output.rate")
            Text(L.text("output.note")).font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(12).card()
        .onChange(of: model.settings) { _, _ in model.persistPreferences() }
    }

    private var history: some View {
        VStack(spacing: 10) {
            ForEach(model.records) { record in
                Button {
                    close()
                    model.open(record)
                } label: {
                    IconRow(icon: "film", color: Theme.stone, title: record.name,
                            detail: L.format("history.detail", record.sources.count, L.clock(record.duration), L.mb(record.bytes)),
                            status: L.text(model.path(record) == nil ? "history.only" : record.saved ? "history.saved" : "history.shareable"))
                        .padding(.horizontal, 8)
                }.buttonStyle(.plain).card().accessibilityIdentifier("history.\(record.id)")
            }
            Text(L.text("history.policy")).font(.footnote).foregroundStyle(Theme.muted)
            if !model.records.isEmpty {
                if confirmHistory {
                    Text(L.text("history.confirm")).font(.footnote)
                    PrimaryButton(title: "history.clear", icon: "trash", id: "history.confirm",
                                  secondary: true) { model.clearHistory(); confirmHistory = false }
                } else {
                    IconTile(title: "history.clear", icon: "trash", color: Theme.peach, id: "history.clear") {
                        confirmHistory = true
                    }
                }
            }
        }
    }

    private var fixtures: some View {
        VStack(spacing: 10) {
            ForEach(FixtureVideo.names.indices, id: \.self) { index in
                Button {
                    if let old = chosen.firstIndex(of: index) { chosen.remove(at: old) }
                    else { chosen.append(index) }
                } label: {
                    HStack(spacing: 9) {
                        Image(FixtureVideo.images[index]).resizable().scaledToFill()
                            .frame(width: 68, height: 43).clipped()
                        Text(L.text(FixtureVideo.names[index])).font(.headline)
                        Spacer()
                        if let position = chosen.firstIndex(of: index) { StatusPill(title: String(position + 1)) }
                    }.padding(10).contentShape(Rectangle())
                }.buttonStyle(.plain).card().accessibilityIdentifier("seed.clip.\(index)")
            }
            Button {
                let index = FixtureVideo.names.count
                if let old = chosen.firstIndex(of: index) { chosen.remove(at: old) }
                else { chosen.append(index) }
            } label: {
                HStack(spacing: 9) {
                    IconMark(icon: "photo", color: Theme.cream)
                    Text(L.text("draft.demoPhoto")).font(.headline)
                    Spacer()
                    if let position = chosen.firstIndex(of: FixtureVideo.names.count) {
                        StatusPill(title: String(position + 1))
                    }
                }.padding(10).contentShape(Rectangle())
            }.buttonStyle(.plain).card().accessibilityIdentifier("seed.photo")
            PrimaryButton(title: "seed.add", icon: "plus", id: "seed.add", enabled: !chosen.isEmpty) {
                seed(chosen)
            }
        }
    }
}
