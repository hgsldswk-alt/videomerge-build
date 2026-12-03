import PhotosUI
import StoreKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@main
@MainActor
struct VideoMergeApp: App {
    var body: some Scene {
        WindowGroup { RootView().preferredColorScheme(.light) }
    }
}

@MainActor
private struct RootView: View {
    @Environment(\.scenePhase) private var scene
    @Environment(\.requestReview) private var requestReview
    @Environment(\.openURL) private var openURL
    @StateObject private var model = VideoModel()
    @State private var panel: Panel?
    @State private var cover: Cover?
    @State private var photoPicker = false
    @State private var filePicker = false
    @State private var fileKind = FileKind.videos
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var shareRequest: ShareRequest?
    @State private var deferredAction: (() -> Void)?
    @State private var pickerReplacesDraft = true
    @State private var cameraStarting = false
    @State private var cameraReplacesDraft = true
    @State private var captured: Result<URL, Error>?

    private enum FileKind { case videos, music }
    private enum Cover: String, Identifiable {
        case transitions, camera
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            Theme.paper.ignoresSafeArea()
            VStack(spacing: 0) {
                screen
                if let issue = model.issue {
                    InlineIssue(key: issue, recovery: cameraRecovery(issue)) { model.issue = nil }
                        .padding(.horizontal, 16).padding(.bottom, 5)
                }
            }
            .allowsHitTesting(model.work == nil)
            .accessibilityHidden(model.work != nil)
            if let work = model.work { WorkOverlay(work: work, cancel: model.cancel) }
        }
        .foregroundStyle(Theme.ink).tint(Theme.redInk)
        .photosPicker(isPresented: $photoPicker, selection: $photoItems,
                      maxSelectionCount: pickerReplacesDraft ? VideoModel.maxClips : max(1, VideoModel.maxClips - model.slots.count),
                      selectionBehavior: .ordered, matching: .any(of: [.videos, .images]), preferredItemEncoding: .current)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            let sources = items.map(ClipSource.photo)
            if pickerReplacesDraft { model.replaceDraft(sources) } else { model.add(sources) }
            photoItems = []
        }
        .fileImporter(isPresented: $filePicker, allowedContentTypes: fileKind == .music ? [.audio] : [.movie, .image, .folder],
                      allowsMultipleSelection: fileKind == .videos) { result in
            switch result {
            case .success(let files):
                if fileKind == .music, let first = files.first { model.chooseMusic(first) }
                else { model.addFiles(files, replaceDraft: pickerReplacesDraft) }
            case .failure:
                model.issue = fileKind == .music ? "error.audio" : "error.video"
            }
        }
        .sheet(item: $panel, onDismiss: finishedPanel) { value in
            PanelView(model: model, panel: value, close: { panel = nil }, navigate: { panel = $0 },
                      musicPicker: { afterPanel { fileKind = .music; filePicker = true } },
                      share: { items in afterPanel { shareRequest = ShareRequest(items: items) } },
                      review: manualReview, milestone: { count in
                          afterPanel { shareMilestone(count) }
                      },
                      seed: { indices in afterPanel { importExamples(indices) } })
        }
        .fullScreenCover(item: $cover, onDismiss: importCapture) { active in
            switch active {
            case .transitions: TransitionsView(model: model, close: { cover = nil })
            case .camera:
                VideoCamera { result in
                    captured = result
                    cover = nil
                }.ignoresSafeArea()
            }
        }
        .sheet(item: $shareRequest) { ActivityView(request: $0) }
        .onChange(of: scene) { _, phase in
            if phase != .active { model.flushDraft() }
        }
        .task(id: idle) {
            guard idle else { return }
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, idle else { return }
            if model.claimReview(isIdle: true) {
                requestReview()
            } else {
                model.offerMilestone()
            }
        }
    }

    @ViewBuilder private var screen: some View {
        switch model.screen {
        case .home:
            HomeView(model: model, photos: { selectPhotos(replacing: true) }, files: { selectFiles(replacing: true) },
                     code: { panel = .code }, settings: { panel = .settings }, shareMilestone: shareMilestone,
                     projects: { panel = .projects }, record: { record(replacing: true) })
        case .editor:
            EditorView(model: model, addPhotos: { selectPhotos(replacing: false) },
                       addFiles: { selectFiles(replacing: false) }, panel: { panel = $0 },
                       transitions: { cover = .transitions }, record: { record(replacing: false) })
        case .result:
            if let result = model.result {
                ResultView(model: model, result: result, share: { share(result) },
                           repeatMerge: { model.home(); selectPhotos(replacing: true) })
            }
        }
    }

    private var idle: Bool {
        scene == .active && model.screen == .home && model.work == nil && model.issue == nil
            && !model.saving && !photoPicker && !filePicker && cover == nil && !cameraStarting
            && panel == nil && shareRequest == nil && deferredAction == nil
    }

    private func selectPhotos(replacing: Bool) {
        pickerReplacesDraft = replacing
        if Launch.seeded { panel = .seed }
        else { photoItems = []; photoPicker = true }
    }

    private func selectFiles(replacing: Bool) {
        pickerReplacesDraft = replacing
        fileKind = .videos
        filePicker = true
    }

    private func importExamples(_ indices: [Int]) {
        let sources: [ClipSource] = indices.map { $0 == FixtureVideo.names.count ? .fixturePhoto : .fixture($0) }
        if pickerReplacesDraft { model.replaceDraft(sources) } else { model.add(sources) }
    }

    private func record(replacing: Bool) {
        guard !cameraStarting, cover == nil, model.work == nil else { return }
        cameraReplacesDraft = replacing
        model.issue = nil
        #if DEBUG
        if Launch.seeded, ProcessInfo.processInfo.arguments.contains("-camera-fixture") {
            captured = Result {
                let folder = try Sandbox.directory("Camera", parent: ImportedMovie.staging)
                let target = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
                try FixtureVideo.copy(0, to: target)
                return target
            }
            importCapture()
            return
        }
        #endif
        cameraStarting = true
        Task {
            let issue = await CameraAccess.request()
            cameraStarting = false
            if let issue { model.issue = issue }
            else { cover = .camera }
        }
    }

    private func importCapture() {
        guard let result = captured else { return }
        captured = nil
        switch result {
        case .success(let url):
            let source = ClipSource.recording(url, Date())
            if cameraReplacesDraft { model.replaceDraft([source]) } else { model.add([source]) }
        case .failure:
            model.issue = "camera.failed"
        }
    }

    private func cameraRecovery(_ issue: String) -> (() -> Void)? {
        guard issue == "camera.permission" || issue == "camera.microphone",
              let url = URL(string: UIApplication.openSettingsURLString) else { return nil }
        return { openURL(url) }
    }

    private func afterPanel(_ action: @escaping () -> Void) {
        deferredAction = action
        panel = nil
    }

    private func finishedPanel() {
        let action = deferredAction
        deferredAction = nil
        action?()
    }

    private func manualReview() {
        guard let url = Launch.storeURL, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        components.queryItems = [URLQueryItem(name: "action", value: "write-review")]
        if let link = components.url { afterPanel { openURL(link) } }
    }

    private func share(_ result: MediaResult) {
        guard let url = model.path(result) else { return }
        var items: [Any] = [url]
        if model.includeStoreLink, let link = Launch.storeURL {
            items.append(L.format("share.caption", result.sources.count) + "\n" + link.absoluteString)
        }
        shareRequest = ShareRequest(items: items) { completed in
            if completed { model.delivered(result) }
        }
    }

    private func shareMilestone(_ count: Int) {
        guard let card = ShareCardView.image(count: count) else { return }
        var items: [Any] = [card, L.text("milestone.tag")]
        if let link = Launch.storeURL { items.append(link) }
        shareRequest = ShareRequest(items: items)
    }
}
