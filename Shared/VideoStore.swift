import Foundation

struct VideoStore {
    static let lifetime: TimeInterval = 7 * 24 * 3600
    static let budget: Int64 = 2_000_000_000
    let workspace: URL
    let outputs: URL
    private let projects: URL
    private let manifest: URL

    init() throws {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let location = Launch.seeded ? "VideoMergeSeed" : "VideoMerge"
        var root = try Sandbox.directory(location, parent: base)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        workspace = try Sandbox.directory(location + "Work")
        outputs = try Sandbox.directory("Finished", parent: root)
        projects = try Sandbox.directory("Projects", parent: root)
        manifest = root.appendingPathComponent("records.json")
    }

    func savedRecords() -> [MediaResult] {
        guard let data = try? Data(contentsOf: manifest) else { return [] }
        return (try? JSONDecoder().decode([MediaResult].self, from: data)) ?? []
    }

    func save(_ records: [MediaResult]) throws {
        try JSONEncoder().encode(records).write(to: manifest, options: .atomic)
    }

    func url(_ record: MediaResult) -> URL {
        outputs.appendingPathComponent(record.id.uuidString, isDirectory: true)
            .appendingPathComponent(record.name)
    }

    func exists(_ record: MediaResult) -> Bool { FileManager.default.fileExists(atPath: url(record).path) }

    func commit(_ result: MediaResult, staged: URL) throws -> MediaResult {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.calendar = Calendar(identifier: .gregorian)
        stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let forbidden = CharacterSet(charactersIn: "<>:\"/\\|?*").union(.controlCharacters)
        let prefix = L.text("app.title").components(separatedBy: forbidden).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        let filename = "\(prefix.isEmpty ? "Video Merge" : prefix) \(stamp.string(from: result.created)).mp4"
        let entry = MediaResult(id: result.id, name: filename,
                                duration: result.duration, bytes: result.bytes, width: result.width,
                                height: result.height, fps: result.fps, capture: result.capture,
                                created: result.created, sources: result.sources)
        let final = url(entry)
        _ = try Sandbox.directory(entry.id.uuidString, parent: outputs)
        do { try FileManager.default.moveItem(at: staged, to: final) }
        catch { remove(entry); throw error }
        return entry
    }

    func remove(_ record: MediaResult) { Sandbox.remove(url(record).deletingLastPathComponent()) }

    func prune(_ records: [MediaResult], pinned: UUID? = nil) {
        var retained: Int64 = 0
        for record in records where exists(record) {
            if record.id == pinned || (Date().timeIntervalSince(record.created) < Self.lifetime
                                      && retained + record.bytes <= Self.budget) {
                retained += record.bytes
            } else {
                remove(record)
            }
        }
        let ids = Set(records.map { $0.id.uuidString })
        for url in children(outputs) where !ids.contains(url.lastPathComponent) { Sandbox.remove(url) }
    }

    func resetWork() {
        for url in children(workspace) { Sandbox.remove(url) }
    }

    func project(_ id: UUID) -> URL {
        projects.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func savedDrafts() -> [ProjectDraft] {
        children(projects).compactMap { directory in
            let file = directory.appendingPathComponent("project.json")
            guard let data = try? Data(contentsOf: file),
                  let draft = try? JSONDecoder().decode(ProjectDraft.self, from: data),
                  draft.id.uuidString == directory.lastPathComponent else { return nil }
            return draft
        }.sorted { $0.updated > $1.updated }
    }

    func saveDraft(_ draft: ProjectDraft) throws {
        let directory = try Sandbox.directory(draft.id.uuidString, parent: projects)
        try JSONEncoder().encode(draft).write(to: directory.appendingPathComponent("project.json"), options: .atomic)
    }

    func deleteDraft(_ id: UUID) throws {
        let url = project(id)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    func pruneDraft(_ draft: ProjectDraft) {
        let retained = draft.folders
        for url in children(project(draft.id))
        where UUID(uuidString: url.lastPathComponent) != nil && !retained.contains(url.lastPathComponent) {
            Sandbox.remove(url)
        }
    }

    private func children(_ url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
    }
}
