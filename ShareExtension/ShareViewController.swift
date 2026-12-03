import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController, UIDocumentPickerDelegate {
    private let status = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    private let choose = UIButton(type: .system)
    private let close = UIButton(type: .system)
    private var staging: URL?
    private var running: Task<Void, Never>?
    private var committed = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.tintColor = UIColor(red: 0.89, green: 0.34, blue: 0.18, alpha: 1)
        status.font = .preferredFont(forTextStyle: .body)
        status.adjustsFontForContentSizeCategory = true
        status.textAlignment = .center
        status.numberOfLines = 0
        status.text = L.text("extension.working")
        status.accessibilityIdentifier = "extension.status"
        choose.setTitle(L.text("extension.choose"), for: .normal)
        choose.addTarget(self, action: #selector(chooseFolder), for: .touchUpInside)
        choose.accessibilityIdentifier = "extension.choose"
        choose.isHidden = true
        close.setTitle(L.text("common.cancel"), for: .normal)
        close.accessibilityIdentifier = "extension.close"
        close.addTarget(self, action: #selector(finish), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [progress, status, choose, close])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            choose.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            close.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])

        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        let providers = items.flatMap { $0.attachments ?? [] }
        guard (1...ShareDraft.limit).contains(providers.count) else {
            presentStatus("extension.limit")
            return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        running = Task { [weak self] in
            guard let self else { return }
            do {
                try await Self.stage(providers, at: folder) { [weak self] position in
                    await self?.setProgress(position, count: providers.count)
                }
                try Task.checkCancellation()
                staging = folder
                presentStatus("extension.ready")
                choose.isHidden = false
            } catch {
                try? FileManager.default.removeItem(at: folder)
                if !Task.isCancelled { presentStatus("extension.failure") }
            }
        }
    }

    @objc private func chooseFolder() {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let destination = urls.first, let staging, !committed else { return }
        choose.isEnabled = false
        close.isEnabled = false
        status.text = L.text("extension.writing")
        running = Task {
            defer { close.isEnabled = true }
            do {
                let name = try await Self.deliver(staging, to: destination)
                committed = true
                status.text = L.format("extension.import", name)
                close.setTitle(L.text("common.done"), for: .normal)
                choose.isHidden = true
                cleanup()
            } catch {
                presentStatus("extension.failure")
                choose.isEnabled = true
            }
        }
    }

    @objc private func finish() {
        running?.cancel()
        cleanup()
        if committed { extensionContext?.completeRequest(returningItems: nil) }
        else { extensionContext?.cancelRequest(withError: CocoaError(.userCancelled)) }
    }

    private func cleanup() {
        if let staging { try? FileManager.default.removeItem(at: staging) }
        staging = nil
    }

    private func setProgress(_ position: Int, count: Int) {
        progress.setProgress(Float(position) / Float(count), animated: true)
        status.text = L.format("progress.part", min(position + 1, count), count)
    }

    private func presentStatus(_ key: String) {
        status.text = L.text(key)
        progress.isHidden = true
        UIAccessibility.post(notification: .layoutChanged, argument: status)
    }

    private nonisolated static func stage(_ providers: [NSItemProvider], at folder: URL,
                                          update: (Int) async -> Void) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var entries: [ShareDraft.Entry] = []
        for (index, provider) in providers.enumerated() {
            try Task.checkCancellation()
            entries.append(try await load(provider, index: index, folder: folder))
            await update(index + 1)
        }
        let draft = ShareDraft(version: 1, items: entries)
        _ = try draft.validated()
        try JSONEncoder().encode(draft).write(to: folder.appendingPathComponent(ShareDraft.manifest), options: .atomic)
    }

    private nonisolated static func load(_ provider: NSItemProvider, index: Int, folder: URL) async throws -> ShareDraft.Entry {
        let type = provider.registeredTypeIdentifiers.compactMap { UTType($0) }.first { $0.conforms(to: .movie) }
        if let type {
            do {
                return try await withCheckedThrowingContinuation { continuation in
                    _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                        continuation.resume(with: Result {
                            guard let url else { throw error ?? CocoaError(.fileReadUnknown) }
                            return try copy(url, type: type, suggested: provider.suggestedName, index: index, folder: folder)
                        })
                    }
                }
            } catch {
                guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { throw error }
            }
        }
        guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                continuation.resume(with: Result {
                    let location = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                    guard let location, location.isFileURL, let type = UTType(filenameExtension: location.pathExtension),
                          type.conforms(to: .movie) else { throw error ?? CocoaError(.fileReadUnsupportedScheme) }
                    return try copy(location, type: type, suggested: provider.suggestedName, index: index, folder: folder)
                })
            }
        }
    }

    private nonisolated static func copy(_ url: URL, type: UTType, suggested: String?, index: Int,
                                         folder: URL) throws -> ShareDraft.Entry {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var coordination: NSError?
        var result: Result<ShareDraft.Entry, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordination) { readable in
            result = Result {
                guard try readable.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                let suffix = readable.pathExtension.isEmpty ? type.preferredFilenameExtension ?? "mov" : readable.pathExtension
                let filename = String(format: "%02d", index + 1) + "." + suffix
                let title = (suggested as NSString?)?.lastPathComponent ?? readable.lastPathComponent
                try FileManager.default.copyItem(at: readable, to: folder.appendingPathComponent(filename))
                return ShareDraft.Entry(filename: filename, title: title.isEmpty ? filename : String(title.prefix(200)))
            }
        }
        if let coordination { throw coordination }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    private nonisolated static func deliver(_ staging: URL, to folder: URL) async throws -> String {
        let sid = UUID().uuidString
        let name = "Video Merge " + String(sid.prefix(8))
        let hidden = folder.appendingPathComponent(".VideoMerge-" + sid, isDirectory: true)
        let final = folder.appendingPathComponent(name, isDirectory: true)
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        var coordination: NSError?
        var result: Result<String, Error>?
        NSFileCoordinator().coordinate(writingItemAt: folder, options: [], error: &coordination) { _ in
            result = Result {
                defer { try? FileManager.default.removeItem(at: hidden) }
                try FileManager.default.copyItem(at: staging, to: hidden)
                try FileManager.default.moveItem(at: hidden, to: final)
                return name
            }
        }
        if let coordination { throw coordination }
        guard let result else { throw CocoaError(.fileWriteUnknown) }
        return try result.get()
    }
}
