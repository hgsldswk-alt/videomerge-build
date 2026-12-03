import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum ClipSource {
    case photo(PhotosPickerItem)
    case file(URL, name: String?, scope: URL?)
    case fixture(Int)
    case fixturePhoto
    case recording(URL, Date)
    case unavailable(String?)

    var name: String? {
        switch self {
        case .photo: return nil
        case .file(let url, let name, _): return name ?? url.lastPathComponent
        case .fixture(let index): return L.text(FixtureVideo.names[index])
        case .fixturePhoto: return L.text("draft.demoPhoto")
        case .recording: return L.text("camera.recording")
        case .unavailable(let name): return name
        }
    }

    var canRetry: Bool {
        if case .unavailable = self { return false }
        return true
    }
}

struct ClipSlot: Identifiable {
    var id = UUID()
    let source: ClipSource
    let selection: Int
    var clip: Clip?
    var issue: String?
}

struct WorkState {
    var key: String
    var progress: Double?
    var index: Int?
    var count: Int?
    var cancelling = false
}

enum Screen { case home, editor, result }

enum ClipOrder: String, CaseIterable, Codable {
    case selection, recorded, manual
    var key: String { "order." + rawValue }
}

@MainActor
final class VideoModel: ObservableObject {
    static let maxClips = 30
    @Published var screen: Screen = .home
    @Published private(set) var slots: [ClipSlot] = []
    @Published var selected: UUID? { didSet { scheduleDraftSave() } }
    @Published var settings = MergeSettings() { didSet { scheduleDraftSave() } }
    @Published private(set) var order: ClipOrder = .selection
    @Published var junctions: [Junction: Transition] = [:] { didSet { scheduleDraftSave() } }
    @Published var music: Music? { didSet { scheduleDraftSave() } }
    @Published private(set) var work: WorkState?
    @Published var issue: String?
    @Published private(set) var records: [MediaResult] = []
    @Published private(set) var drafts: [ProjectDraft] = []
    @Published private(set) var result: MediaResult?
    @Published var saving = false
    @Published var milestone: Int?
    @Published var includeStoreLink = true
    @Published var rememberSettings = true
    private var usage = Usage()
    private var previousPreset: (settings: MergeSettings, junctions: [Junction: Transition])?
    private var job: Task<Void, Never>?
    private var draftID: UUID?
    private var draftName: String?
    private var switchingDraft = false
    private var draftDirty = false
    private var pendingDraftSave: Task<Void, Never>?
    private var background: UIBackgroundTaskIdentifier = .invalid
    private let store: VideoStore?
    private let preferences: UserDefaults

    init() {
        preferences = Launch.seeded ? (UserDefaults(suiteName: "VideoMergeSeed") ?? .standard) : .standard
        store = try? VideoStore()
        if Launch.seeded, ProcessInfo.processInfo.arguments.contains("-reset") {
            if let store {
                for record in store.savedRecords() { store.remove(record) }
                try? store.save([])
                for draft in store.savedDrafts() { try? store.deleteDraft(draft.id) }
            }
            for key in ["settings", "usage", "includeStoreLink", "rememberSettings"] {
                preferences.removeObject(forKey: key)
            }
        }
        store?.resetWork()
        Sandbox.remove(ImportedMovie.staging)
        records = store?.savedRecords() ?? []
        drafts = store?.savedDrafts() ?? []
        for draft in drafts { store?.pruneDraft(draft) }
        store?.prune(records)
        issue = store == nil ? "error.space" : nil
        if let data = preferences.data(forKey: "settings"),
           let saved = try? JSONDecoder().decode(MergeSettings.self, from: data) { settings = saved }
        if let data = preferences.data(forKey: "usage"),
           let state = try? JSONDecoder().decode(Usage.self, from: data) { usage = state }
        includeStoreLink = preferences.object(forKey: "includeStoreLink") as? Bool ?? true
        rememberSettings = preferences.object(forKey: "rememberSettings") as? Bool ?? true
    }

    var clips: [Clip] { slots.compactMap(\.clip) }
    var ready: Bool { slots.count >= 2 && slots.allSatisfy { $0.clip != nil } && work == nil }
    var plan: MergePlan { MergePlan(clips: clips, settings: settings, junctions: junctions, music: music) }
    var hasDraft: Bool { draftID != nil || !drafts.isEmpty }
    var selectedClip: Clip? { slots.first(where: { $0.id == selected })?.clip }

    func path(_ record: MediaResult) -> URL? {
        guard let store, store.exists(record) else { return nil }
        return store.url(record)
    }

    func home() {
        guard work == nil, !saving else { return }
        guard flushDraft() else { return }
        screen = .home
        if let draft = drafts.first(where: { $0.id == draftID }) { store?.pruneDraft(draft) }
        result = nil
        issue = nil
        store?.prune(records)
    }

    func resume() {
        if draftID != nil {
            screen = .editor
            issue = nil
        } else if let first = drafts.first {
            openDraft(first)
        }
    }

    func replaceDraft(_ sources: [ClipSource]) {
        guard work == nil, !sources.isEmpty else { return }
        guard sources.count <= Self.maxClips else { issue = "error.limit"; return }
        guard flushDraft() else { return }
        if draftID != nil { clearActiveDraft() }
        add(sources)
    }

    func add(_ sources: [ClipSource]) {
        guard work == nil, !sources.isEmpty, store != nil else { return }
        let available = Self.maxClips - slots.count
        guard sources.count <= available else { issue = "error.limit"; return }
        if draftID == nil { draftID = UUID() }
        let next = (slots.map(\.selection).max() ?? -1) + 1
        let added = sources.enumerated().map { ClipSlot(source: $0.element, selection: next + $0.offset) }
        slots.append(contentsOf: added)
        screen = .editor
        draftDirty = true
        if flushDraft() { importSlots(added.map(\.id)) }
    }

    func addFiles(_ urls: [URL], replaceDraft shouldReplace: Bool) {
        guard !urls.isEmpty else { return }
        do {
            let sources = try urls.flatMap { url -> [ClipSource] in
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                if isDirectory {
                    return try ShareDraft.read(url).map { entry in
                        .file(url.appendingPathComponent(entry.filename), name: entry.title, scope: url)
                    }
                }
                return [.file(url, name: nil, scope: url)]
            }
            let max = shouldReplace ? Self.maxClips : Self.maxClips - slots.count
            guard sources.count <= max else { issue = "error.limit"; return }
            if shouldReplace { replaceDraft(sources) } else { add(sources) }
        } catch {
            issue = "error.draft"
        }
    }

    func retry(_ id: UUID) {
        guard let slot = slots.first(where: { $0.id == id }), slot.clip == nil, slot.source.canRetry else { return }
        importSlots([id])
    }

    func remove(_ id: UUID) {
        guard work == nil, let index = slots.firstIndex(where: { $0.id == id }) else { return }
        if case .recording(let url, _) = slots[index].source { Sandbox.remove(url) }
        slots.remove(at: index)
        junctions = junctions.filter { $0.key.first != id && $0.key.second != id }
        if selected == id { selected = slots.first(where: { $0.clip != nil })?.id }
        draftDirty = true
        _ = flushDraft()
    }

    private func clearActiveDraft() {
        switchingDraft = true
        defer { switchingDraft = false }
        for slot in slots {
            if case .recording(let url, _) = slot.source { Sandbox.remove(url) }
        }
        draftID = nil
        draftName = nil
        draftDirty = false
        slots = []
        selected = nil
        order = .selection
        junctions = [:]
        music = nil
        previousPreset = nil
        settings = .init()
        if rememberSettings, let data = preferences.data(forKey: "settings"),
           let saved = try? JSONDecoder().decode(MergeSettings.self, from: data) { settings = saved }
    }

    func openDraft(_ draft: ProjectDraft) {
        guard work == nil, let store, flushDraft() else { return }
        if draftID == draft.id { resume(); return }
        clearActiveDraft()
        switchingDraft = true
        defer { switchingDraft = false }
        draftID = draft.id
        draftName = draft.name
        let folder = store.project(draft.id)
        slots = draft.slots.map { slot in
            let clip = slot.clip?.restore(id: slot.id, in: folder)
            return ClipSlot(id: slot.id, source: .unavailable(slot.name), selection: slot.selection, clip: clip,
                            issue: clip == nil ? "draft.reselect" : nil)
        }
        selected = slots.first { $0.id == draft.selected && $0.clip != nil }?.id
            ?? slots.first { $0.clip != nil }?.id
        settings = draft.settings
        order = draft.order
        junctions = draft.junctions
        music = draft.music?.restore(in: folder)
        screen = .editor
        issue = draft.music != nil && music == nil ? "error.audio" : nil
    }

    func renameDraft(_ id: UUID, to value: String) {
        guard flushDraft(), let store, var draft = drafts.first(where: { $0.id == id }) else { return }
        let name = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        draft.name = name.isEmpty ? nil : name
        draft.updated = Date()
        do {
            try store.saveDraft(draft)
            if draftID == id { draftName = draft.name }
            updateDraftList(draft)
        } catch { issue = "draft.saveFailed" }
    }

    func deleteDraft(_ id: UUID) {
        guard work == nil, let store else { return }
        do {
            try store.deleteDraft(id)
            if id == draftID {
                pendingDraftSave?.cancel()
                pendingDraftSave = nil
                clearActiveDraft()
            }
            drafts.removeAll { $0.id == id }
        } catch { issue = "draft.saveFailed" }
    }

    private func scheduleDraftSave() {
        guard !switchingDraft, draftID != nil else { return }
        draftDirty = true
        pendingDraftSave?.cancel()
        pendingDraftSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            _ = self?.flushDraft()
        }
    }

    @discardableResult
    func flushDraft() -> Bool {
        guard let id = draftID, let store, !switchingDraft else { return true }
        guard draftDirty else { return true }
        pendingDraftSave?.cancel()
        pendingDraftSave = nil
        do {
            try saveDraft(id, store: store)
            draftDirty = false
            return true
        } catch {
            issue = "draft.saveFailed"
            return false
        }
    }

    private func saveDraft(_ id: UUID, store: VideoStore) throws {
        let snapshot = ProjectDraft(id: id, updated: Date(), name: draftName, slots: slots.map {
            ProjectDraft.Slot(id: $0.id, selection: $0.selection, name: $0.clip?.name ?? $0.source.name,
                              clip: $0.clip.flatMap(DraftClip.init))
        }, selected: selected, settings: settings, order: order, junctions: junctions, music: music.flatMap(DraftMusic.init))
        try store.saveDraft(snapshot)
        updateDraftList(snapshot)
    }

    private func updateDraftList(_ draft: ProjectDraft) {
        drafts.removeAll { $0.id == draft.id }
        drafts.insert(draft, at: 0)
    }

    func sort(_ selection: ClipOrder) {
        guard work == nil, selection != .manual else { return }
        if selection == .recorded { sortByCaptureDate() }
        else { slots.sort { $0.selection < $1.selection } }
        order = selection
        scheduleDraftSave()
    }

    func move(_ id: UUID, to destination: Int) {
        guard work == nil, let index = slots.firstIndex(where: { $0.id == id }),
              slots.indices.contains(destination), destination != index else { return }
        let slot = slots.remove(at: index)
        slots.insert(slot, at: destination)
        order = .manual
        scheduleDraftSave()
    }

    func trim(_ value: Double, start: Bool) {
        guard let selected, let index = slots.firstIndex(where: { $0.id == selected }),
              var clip = slots[index].clip else { return }
        if start { clip.trim.setStart(value) } else { clip.trim.setEnd(value, limit: clip.duration) }
        slots[index].clip = clip
        scheduleDraftSave()
    }

    func toggleMute() {
        guard let selected, let index = slots.firstIndex(where: { $0.id == selected }) else { return }
        slots[index].clip?.muted.toggle()
        scheduleDraftSave()
    }

    func cycleSpeed() {
        guard let selected, let index = slots.firstIndex(where: { $0.id == selected }),
              let current = slots[index].clip?.speed else { return }
        let options = Clip.speeds
        let next = options[((options.firstIndex(of: current) ?? 0) + 1) % options.count]
        slots[index].clip?.speed = next
        scheduleDraftSave()
    }

    func editAppearance(_ id: UUID, _ edit: (inout ClipAppearance) -> Void) {
        guard work == nil, let index = slots.firstIndex(where: { $0.id == id }),
              var clip = slots[index].clip else { return }
        edit(&clip.appearance)
        slots[index].clip = clip
        scheduleDraftSave()
    }

    func apply(_ settings: MergeSettings) {
        previousPreset = (self.settings, junctions)
        self.settings = settings
        junctions = [:]
        persistPreferences()
    }

    var canUndoPreset: Bool { previousPreset != nil }

    func undoPreset() {
        guard let previousPreset else { return }
        settings = previousPreset.settings
        junctions = previousPreset.junctions
        self.previousPreset = nil
        persistPreferences()
    }

    func persistPreferences() {
        if rememberSettings, let data = try? JSONEncoder().encode(settings) {
            preferences.set(data, forKey: "settings")
        } else {
            preferences.removeObject(forKey: "settings")
        }
        preferences.set(rememberSettings, forKey: "rememberSettings")
        preferences.set(includeStoreLink, forKey: "includeStoreLink")
    }

    func chooseMusic(_ url: URL) {
        guard work == nil, let store, let draftID else { return }
        let project = store.project(draftID)
        run(WorkState(key: "progress.prepare")) {
            let folder = try Sandbox.directory(UUID().uuidString, parent: project)
            var kept = false
            defer { if !kept { Sandbox.remove(folder) } }
            let target = folder.appendingPathComponent(url.lastPathComponent)
            let track = try await Self.importMusic(url, to: target)
            try Task.checkCancellation()
            self.removeMusic()
            self.music = track
            kept = true
            self.flushDraft()
        }
    }

    func removeMusic() {
        music = nil
    }

    func merge() {
        guard ready, let store, flushDraft() else { return }
        let plan = self.plan
        run(WorkState(key: MergeStage.prepare.key, index: 1, count: plan.clips.count), backgroundWork: true) {
            let directory = try Sandbox.directory(UUID().uuidString, parent: store.workspace)
            defer { Sandbox.remove(directory) }
            let staging = directory.appendingPathComponent("Writing.mp4")
            let silence = directory.appendingPathComponent("Silence.caf")
            try await Self.prepareSilence(silence)
            let output = try await Merger.export(plan, to: staging, silenceURL: silence) { stage, fraction, index in
                await self.updateMerge(stage, progress: fraction, index: index, count: plan.clips.count)
            }
            try Task.checkCancellation()
            let saved = try store.commit(output, staged: staging)
            let retained = Array(([saved] + self.records).prefix(10))
            do { try store.save(retained) }
            catch { store.remove(saved); throw error }
            store.prune(retained, pinned: saved.id)
            self.records = retained
            self.usage.merged()
            self.persistUsage()
            self.persistPreferences()
            self.result = saved
            self.screen = .result
        }
    }

    func open(_ record: MediaResult) {
        guard path(record) != nil else { issue = "history.missing"; return }
        issue = nil
        result = record
        screen = .result
    }

    func saveToPhotos() {
        guard !saving, let result, !result.saved, let url = path(result) else { return }
        saving = true
        issue = nil
        Task {
            defer { saving = false }
            do {
                try await PhotoDelivery.save(url, capture: result.capture)
                guard let index = records.firstIndex(where: { $0.id == result.id }) else { return }
                records[index].saved = true
                if self.result?.id == result.id { self.result = records[index] }
                try? store?.save(records)
                delivered(result)
            } catch {
                issue = "error.photos"
            }
        }
    }

    func delivered(_ record: MediaResult) {
        usage.recordDelivery(sources: record.sources)
        persistUsage()
    }

    func claimReview(isIdle: Bool) -> Bool {
        let requested = usage.claimReview(version: Launch.version, idle: isIdle && !Launch.seeded)
        if requested { persistUsage() }
        return requested
    }

    var earnedMilestones: [Int] { usage.earnedMilestones }

    func offerMilestone() {
        guard milestone == nil else { return }
        milestone = usage.claimMilestone()
        persistUsage()
    }

    func clearHistory() {
        guard let store else { return }
        do {
            try store.save([])
            for record in records { store.remove(record) }
            records = []
            result = nil
        } catch {
            issue = "error.output"
        }
    }

    func cancel() {
        guard work != nil else { return }
        work?.cancelling = true
        job?.cancel()
    }

    private func importSlots(_ ids: [UUID]) {
        guard work == nil, let store, let draftID, !ids.isEmpty else { return }
        let project = store.project(draftID)
        run(WorkState(key: "progress.download", index: 1, count: ids.count)) {
            defer {
                if self.order == .recorded {
                    self.sortByCaptureDate()
                    self.draftDirty = true
                }
                self.flushDraft()
            }
            for (position, id) in ids.enumerated() {
                try Task.checkCancellation()
                guard let index = self.slots.firstIndex(where: { $0.id == id }) else { continue }
                self.slots[index].issue = nil
                self.work = WorkState(key: "progress.download", index: position + 1, count: ids.count)
                let source = self.slots[index].source
                let slot = try Sandbox.directory(UUID().uuidString, parent: project)
                var retained = false
                defer { if !retained { Sandbox.remove(slot) } }
                do {
                    let movie: ImportedMovie
                    if case .photo(let item) = source {
                        let imported = try await PhotoTransfer().load(item) { self.work?.progress = $0 }
                        defer { Sandbox.remove(imported.url) }
                        let target = slot.appendingPathComponent(imported.url.lastPathComponent)
                        try FileManager.default.moveItem(at: imported.url, to: target)
                        movie = ImportedMovie(url: target, name: imported.name, identity: imported.identity,
                                              isStill: imported.isStill)
                    } else {
                        movie = try await Self.materialize(source, at: slot)
                    }
                    var clip: Clip
                    if movie.isStill {
                        clip = try await StillVideo.make(from: movie.url, to: slot.appendingPathComponent("Still.mp4"),
                                                         name: movie.name, identity: movie.identity)
                        Sandbox.remove(movie.url)
                    } else {
                        let capture: Date?
                        if case .recording(_, let date) = source { capture = date } else { capture = nil }
                        clip = try await Clip.load(movie.url, name: movie.name, identity: movie.identity, date: capture)
                    }
                    clip.id = id
                    try Task.checkCancellation()
                    if let thumbnail = clip.thumbnail?.jpegData(compressionQuality: 0.78) {
                        try? thumbnail.write(to: DraftFile.thumbnail(for: clip.url), options: .atomic)
                    }
                    self.slots[index].clip = clip
                    if self.selected == nil { self.selected = id }
                    retained = true
                    self.draftDirty = true
                    self.flushDraft()
                    if case .recording(let url, _) = source { Sandbox.remove(url) }
                } catch {
                    try Task.checkCancellation()
                    let fallback = if case .photo = source { "error.cloud" } else { "error.video" }
                    self.slots[index].issue = (error as? MediaIssue)?.key ?? fallback
                }
            }
        }
    }

    private func sortByCaptureDate() {
        slots.sort {
            let lhs = $0.clip?.date ?? .distantFuture
            let rhs = $1.clip?.date ?? .distantFuture
            return lhs == rhs ? $0.selection < $1.selection : lhs < rhs
        }
    }

    private nonisolated static func materialize(_ source: ClipSource, at folder: URL) async throws -> ImportedMovie {
        switch source {
        case .file(let url, let name, let scope):
            let access = scope?.startAccessingSecurityScopedResource() ?? false
            defer { if access { scope?.stopAccessingSecurityScopedResource() } }
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .contentTypeKey])
            guard values.isSymbolicLink != true else { throw MediaIssue.unsupported }
            let target = folder.appendingPathComponent(url.lastPathComponent)
            let identity = try Sandbox.copy(url, to: target)
            let type = values.contentType ?? UTType(filenameExtension: url.pathExtension)
            return ImportedMovie(url: target, name: name ?? url.lastPathComponent, identity: identity,
                                 isStill: type?.conforms(to: .image) == true)
        case .fixture(let index):
            let target = folder.appendingPathComponent("Demo-\(index).mp4")
            try FixtureVideo.copy(index, to: target)
            return ImportedMovie(url: target, name: L.text(FixtureVideo.names[index]), identity: "fixture-\(index)")
        case .fixturePhoto:
            let target = folder.appendingPathComponent("Demo.jpg")
            guard let data = UIImage(named: "SeedRoad")?.jpegData(compressionQuality: 0.9)
            else { throw MediaIssue.unsupported }
            try data.write(to: target, options: .atomic)
            return ImportedMovie(url: target, name: L.text("draft.demoPhoto"), identity: "fixture-photo", isStill: true)
        case .recording(let url, _):
            let target = folder.appendingPathComponent("Recording").appendingPathExtension(url.pathExtension)
            let identity = try Sandbox.copy(url, to: target)
            return ImportedMovie(url: target, name: L.text("camera.recording"), identity: identity)
        case .photo, .unavailable:
            throw MediaIssue.cloud
        }
    }

    private nonisolated static func importMusic(_ source: URL, to target: URL) async throws -> Music {
        _ = try Sandbox.copy(source, to: target)
        return try await Music.open(target, name: source.lastPathComponent)
    }

    private nonisolated static func prepareSilence(_ url: URL) async throws {
        try Merger.makeSilence(at: url)
    }

    private func updateMerge(_ stage: MergeStage, progress: Double?, index: Int?, count: Int) {
        guard work?.cancelling != true else { return }
        work = WorkState(key: stage.key, progress: progress, index: index, count: count)
    }

    private func run(_ state: WorkState, backgroundWork: Bool = false, operation: @escaping () async throws -> Void) {
        guard work == nil else { return }
        issue = nil
        work = state
        if backgroundWork {
            background = UIApplication.shared.beginBackgroundTask(withName: "VideoMerge") { [weak self] in
                Task { @MainActor in self?.cancel() }
            }
        }
        job = Task {
            defer {
                if background != .invalid {
                    UIApplication.shared.endBackgroundTask(background)
                    background = .invalid
                }
                work = nil
                job = nil
            }
            do { try await operation() }
            catch {
                if !Task.isCancelled {
                    let space = (error as NSError).domain == NSCocoaErrorDomain
                        && (error as NSError).code == CocoaError.Code.fileWriteOutOfSpace.rawValue
                    issue = (error as? MediaIssue)?.key ?? (space ? "error.space" : "error.output")
                }
            }
        }
    }

    private func persistUsage() {
        if let data = try? JSONEncoder().encode(usage) { preferences.set(data, forKey: "usage") }
    }
}
