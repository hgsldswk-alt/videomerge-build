import UIKit

struct DraftFile: Codable {
    let folder: UUID
    let name: String

    init?(_ url: URL) {
        guard let folder = UUID(uuidString: url.deletingLastPathComponent().lastPathComponent) else { return nil }
        self.folder = folder
        name = url.lastPathComponent
    }

    func url(in project: URL) -> URL? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { return nil }
        return project.appendingPathComponent(folder.uuidString, isDirectory: true).appendingPathComponent(name)
    }

    static func thumbnail(for media: URL) -> URL {
        media.deletingLastPathComponent().appendingPathComponent("Preview.thumb")
    }
}

struct DraftClip: Codable {
    let file: DraftFile
    let name: String
    let identity: String
    let date: Date?
    let presentation: CGSize
    let rate: Float
    let hdr: Bool
    let duration: Double
    let trim: Trim
    let isStill: Bool
    let appearance: ClipAppearance
    let muted: Bool
    let speed: Double

    init?(_ clip: Clip) {
        guard let file = DraftFile(clip.url) else { return nil }
        self.file = file
        name = clip.name
        identity = clip.identity
        date = clip.date
        presentation = clip.presentation
        rate = clip.rate
        hdr = clip.hdr
        duration = clip.duration
        trim = clip.trim
        isStill = clip.isStill
        appearance = clip.appearance
        muted = clip.muted
        speed = clip.speed
    }

    func restore(id: UUID, in project: URL) -> Clip? {
        guard let url = file.url(in: project), FileManager.default.fileExists(atPath: url.path) else { return nil }
        let thumbnail = UIImage(contentsOfFile: DraftFile.thumbnail(for: url).path)
        return Clip(id: id, url: url, name: name, identity: identity, date: date, presentation: presentation,
                    rate: rate, hdr: hdr, thumbnail: thumbnail, duration: duration, trim: trim, isStill: isStill,
                    appearance: appearance, muted: muted, speed: speed)
    }
}

struct DraftMusic: Codable {
    let file: DraftFile
    let name: String
    let originalVolume: Double
    let musicVolume: Double
    let loop: Bool

    init?(_ music: Music) {
        guard let file = DraftFile(music.url) else { return nil }
        self.file = file
        name = music.name
        originalVolume = music.originalVolume
        musicVolume = music.musicVolume
        loop = music.loop
    }

    func restore(in project: URL) -> Music? {
        guard let url = file.url(in: project), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return Music(url: url, name: name, originalVolume: originalVolume, musicVolume: musicVolume, loop: loop)
    }
}

struct ProjectDraft: Identifiable, Codable {
    struct Slot: Codable {
        let id: UUID
        let selection: Int
        let name: String?
        let clip: DraftClip?
    }

    let id: UUID
    var updated: Date
    var name: String?
    let slots: [Slot]
    let selected: UUID?
    let settings: MergeSettings
    let order: ClipOrder
    let junctions: [Junction: Transition]
    let music: DraftMusic?

    var title: String { name ?? slots.first?.name ?? L.text("draft.untitled") }
    var folders: Set<String> {
        Set((slots.compactMap { $0.clip?.file.folder } + [music?.file.folder].compactMap { $0 }).map(\.uuidString))
    }
}
