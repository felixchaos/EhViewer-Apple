import CoreTransferable
import Foundation
import Observation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

nonisolated struct PickedLocalAppearanceImage: Transferable {
    let png: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            Self(png: try AccountAvatarFiles.importImage(from: received.file))
        }
    }
}

/// A store-issued permit for a single mutation. An editor can check it to
/// silence a retired result, but the store checks it again at the disk write.
@MainActor struct LocalAppearanceImageWrite {
    let isCurrent: () -> Bool
    let commit: (Data) throws -> Void
}

/// The two editors use the same native picker/decoder lifecycle while their
/// stores independently decide which outstanding write is still current.
@MainActor @Observable
final class LocalAppearanceImageImport {
    enum Source: Equatable { case photos, files }
    private struct Choice {
        let source: Source
        let write: LocalAppearanceImageWrite
    }

    var showsPhotos = false
    var showsFiles = false
    var photo: PhotosPickerItem?
    var failure: String?
    @ObservationIgnored private var choice: Choice?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var request: UUID?

    func pick(_ source: Source, write: LocalAppearanceImageWrite?) {
        retire()
        guard let write else { return }
        choice = Choice(source: source, write: write)
        switch source {
        case .photos: showsPhotos = true
        case .files: showsFiles = true
        }
    }

    func acceptPhoto(_ selection: PhotosPickerItem?) {
        guard let selection, let write = take(.photos) else { return }
        photo = nil
        load(write) {
            guard let picked = try await selection.loadTransferable(type: PickedLocalAppearanceImage.self) else {
                throw AccountAvatarFiles.ImportError.invalidImage
            }
            return picked.png
        }
    }

    func acceptFiles(_ result: Result<[URL], Error>) {
        guard let write = take(.files), write.isCurrent() else { return }
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            importFile(url, write: write)
        case .failure(let error):
            if !Self.isCancellation(error) { failure = "无法读取此文件。" }
        }
    }

    func cancelFiles() {
        _ = take(.files)
    }

    private func take(_ source: Source) -> LocalAppearanceImageWrite? {
        guard choice?.source == source else { return nil }
        defer { choice = nil }
        return choice?.write
    }

    func importFile(_ url: URL, write: LocalAppearanceImageWrite) {
        load(write) {
            let operation = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let png = try AccountAvatarFiles.importImage(from: url)
                try Task.checkCancellation()
                return png
            }
            return try await withTaskCancellationHandler {
                try await operation.value
            } onCancel: {
                operation.cancel()
            }
        }
    }

    @discardableResult
    func load(_ write: LocalAppearanceImageWrite, decode: @escaping @MainActor () async throws -> Data)
        -> Task<Void, Never> {
        work?.cancel()
        failure = nil
        let id = UUID()
        request = id
        let task = Task { [weak self] in
            defer {
                if let self, request == id { request = nil; work = nil }
            }
            guard !Task.isCancelled, write.isCurrent() else { return }
            do {
                let png = try await decode()
                guard let self, request == id, !Task.isCancelled, write.isCurrent() else { return }
                try write.commit(png)
            } catch {
                guard let self, request == id, !Task.isCancelled, write.isCurrent(),
                      !Self.isCancellation(error) else { return }
                failure = (error as? AccountAvatarFiles.ImportError)?.errorDescription ?? "无法设置图片。"
            }
        }
        work = task
        return task
    }

    func retire() {
        work?.cancel()
        work = nil
        request = nil
        choice = nil
        failure = nil
        photo = nil
        showsFiles = false
        showsPhotos = false
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? CocoaError)?.code == .userCancelled
    }
}

struct LocalAppearanceImagePickers: ViewModifier {
    @Bindable var editor: LocalAppearanceImageImport

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $editor.showsPhotos, selection: $editor.photo, matching: .images)
            .fileImporter(isPresented: $editor.showsFiles, allowedContentTypes: [.image],
                          allowsMultipleSelection: false, onCompletion: editor.acceptFiles,
                          onCancellation: editor.cancelFiles)
            .onChange(of: editor.photo) { _, selection in editor.acceptPhoto(selection) }
            .onDisappear(perform: editor.retire)
    }
}
