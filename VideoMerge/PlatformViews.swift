import AVFoundation
import CoreTransferable
import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ImportedMovie: Transferable, Sendable {
    let url: URL
    let name: String
    let identity: String
    var isStill = false

    static var staging: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(
            Launch.seeded ? "VideoMergeSeedPhotoTransfer" : "VideoMergePhotoTransfer", isDirectory: true
        )
    }

    private static func receive(_ source: URL, fallback: String) throws -> ImportedMovie {
        let folder = staging
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suffix = source.pathExtension
        let target = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(suffix.isEmpty ? fallback : suffix)
        let identity = try Sandbox.copy(source, to: target)
        return ImportedMovie(url: target, name: source.lastPathComponent, identity: identity, isStill: fallback == "jpg")
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try receive($0.file, fallback: "mov") }
        FileRepresentation(importedContentType: .image) { try receive($0.file, fallback: "jpg") }
    }
}

@MainActor
enum CameraAccess {
    static var available: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
            && UIImagePickerController.availableMediaTypes(for: .camera)?.contains(UTType.movie.identifier) == true
    }

    static func request() async -> String? {
        guard available else { return "camera.unavailable" }
        guard await AVCaptureDevice.requestAccess(for: .video) else { return "camera.permission" }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { return "camera.microphone" }
        return nil
    }
}

@MainActor
struct VideoCamera: UIViewControllerRepresentable {
    let finished: (Result<URL, Error>?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.movie.identifier]
        picker.cameraCaptureMode = .video
        picker.videoQuality = .typeHigh
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let finished: (Result<URL, Error>?) -> Void

        init(finished: @escaping (Result<URL, Error>?) -> Void) { self.finished = finished }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finished(nil) }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            finished(Result {
                guard let movie = info[.mediaURL] as? URL else { throw MediaIssue.unsupported }
                let folder = try Sandbox.directory("Camera", parent: ImportedMovie.staging)
                let target = folder.appendingPathComponent(UUID().uuidString)
                    .appendingPathExtension(movie.pathExtension.isEmpty ? "mov" : movie.pathExtension)
                try FileManager.default.moveItem(at: movie, to: target)
                return target
            })
        }
    }
}

@MainActor
final class PhotoTransfer {
    private var continuation: CheckedContinuation<ImportedMovie, Error>?
    private var progress: Progress?
    private var observation: Task<Void, Never>?

    func load(_ item: PhotosPickerItem, update: @escaping (Double?) -> Void) async throws -> ImportedMovie {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(throwing: CancellationError()); return }
                self.continuation = continuation
                progress = item.loadTransferable(type: ImportedMovie.self) { result in
                    Task { @MainActor in self.finish(result) }
                }
                observation = Task { @MainActor [weak self] in
                    while let progress = self?.progress, !Task.isCancelled {
                        update(progress.isIndeterminate ? nil : progress.fractionCompleted)
                        try? await Task.sleep(for: .milliseconds(120))
                    }
                }
            }
        } onCancel: {
            Task { @MainActor in
                self.progress?.cancel()
                self.finish(.failure(CancellationError()))
            }
        }
    }

    private func finish(_ result: Result<ImportedMovie?, Error>) {
        guard let continuation else {
            if case .success(let movie?) = result { Sandbox.remove(movie.url) }
            return
        }
        self.continuation = nil
        progress = nil
        observation?.cancel()
        observation = nil
        switch result {
        case .success(let movie?): continuation.resume(returning: movie)
        case .success: continuation.resume(throwing: MediaIssue.cloud)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }
}

struct ShareRequest: Identifiable {
    let id = UUID()
    let items: [Any]
    var completion: (Bool) -> Void = { _ in }
}

struct ActivityView: UIViewControllerRepresentable {
    let request: ShareRequest

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let view = UIActivityViewController(activityItems: request.items, applicationActivities: nil)
        view.completionWithItemsHandler = { _, completed, _, _ in
            Task { @MainActor in request.completion(completed) }
        }
        return view
    }

    func updateUIViewController(_ view: UIActivityViewController, context: Context) {}
}

enum PhotoDelivery {
    static func save(_ url: URL, capture: Date) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw MediaIssue.photos }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.creationDate = capture
            request.addResource(with: .video, fileURL: url, options: nil)
        }
    }
}

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.surface.videoGravity = .resizeAspect
        view.surface.player = player
        return view
    }
    func updateUIView(_ view: PlayerLayerView, context: Context) { view.surface.player = player }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var surface: AVPlayerLayer { layer as! AVPlayerLayer }
}
