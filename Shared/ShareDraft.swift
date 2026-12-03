import Foundation

struct ShareDraft: Codable {
    static let limit = 30
    static let manifest = "VideoMergeDraft.json"
    let version: Int
    let items: [Entry]

    struct Entry: Codable {
        let filename: String
        let title: String
    }

    func validated() throws -> [Entry] {
        guard version == 1, (1...Self.limit).contains(items.count),
              Set(items.map(\.filename)).count == items.count else { throw CocoaError(.fileReadCorruptFile) }
        for (index, item) in items.enumerated() {
            let path = item.filename as NSString
            guard path.deletingPathExtension == String(format: "%02d", index + 1),
                  !path.pathExtension.isEmpty,
                  path.pathExtension.utf8.allSatisfy({
                      (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
                  }), !item.title.isEmpty, item.title.count <= 200 else { throw CocoaError(.fileReadCorruptFile) }
        }
        return items
    }

    static func read(_ folder: URL) throws -> [Entry] {
        let url = folder.appendingPathComponent(manifest)
        let attributes = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard attributes.isRegularFile == true, attributes.isSymbolicLink != true,
              (attributes.fileSize ?? .max) <= 65_536 else { throw CocoaError(.fileReadCorruptFile) }
        let draft = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        return try draft.validated()
    }
}
