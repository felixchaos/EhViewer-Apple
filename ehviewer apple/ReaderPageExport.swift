// Keep the actual page file separate from the downsampled reader bitmap.

import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import Photos
import UIKit
#endif

nonisolated struct ReaderPageExport: Sendable, Identifiable {
    let id = UUID()
    let bytes: Data
    let type: UTType
    let basename: String
    let filename: String

    init?(bytes: Data, gid: Int64, page: Int) {
        guard page >= 0, page < Int.max,
              let source = CGImageSourceCreateWithData(bytes as CFData, [
                kCGImageSourceShouldCache: false
              ] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0,
              let identifier = CGImageSourceGetType(source) as String?,
              let type = UTType(identifier),
              let suffix = type.preferredFilenameExtension
        else { return nil }
        self.bytes = bytes
        self.type = type
        // The cached extension is not trusted (e.g. CDN or default .jpg).
        let stem = "\(gid)-\(page + 1)"
        basename = stem
        filename = "\(stem).\(suffix)"
    }

    nonisolated static func readLocalPage(
        in directory: URL, locate: @escaping @Sendable (URL) -> URL?
    ) async -> Data? {
        guard directory.isFileURL else { return nil }
        let read = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled,
                  let stored = locate(directory), stored.isFileURL
            else { return nil as Data? }
            let root = directory.resolvingSymlinksInPath().standardizedFileURL.path
            let file = stored.resolvingSymlinksInPath().standardizedFileURL
            // A page symlink must not expose another file outside this download.
            guard file.deletingLastPathComponent().path == root else { return nil }
            return try? Data(contentsOf: file)
        }
        return await withTaskCancellationHandler {
            await read.value
        } onCancel: {
            read.cancel()
        }
    }
}

nonisolated struct ReaderPageExportDocument: FileDocument {
    static let readableContentTypes: [UTType] = {
        let identifiers = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []
        return [.image] + identifiers.compactMap(UTType.init)
    }()
    let bytes: Data

    init(_ export: ReaderPageExport) {
        bytes = export.bytes
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        bytes = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

// One request per reader. The native picker may change its presentation
// binding before delivering its result; keep the selection until that result.
@MainActor @Observable
final class ReaderPageExportSession {
    enum Destination {
        case file
        #if os(iOS)
        case share, photos
        #endif
    }

    struct FileRequest {
        let id: UUID
        let source: ReaderPageExport
        var isPresented = true
    }

    private enum State {
        case idle
        case working(UUID)
        case file(FileRequest)
        #if os(iOS)
        case share(ReaderPageExport)
        #endif
    }

    private var state = State.idle
    @ObservationIgnored private var work: Task<Void, Never>?

    var file: FileRequest? {
        if case .file(let file) = state { return file }
        return nil
    }

    #if os(iOS)
    var share: ReaderPageExport? {
        if case .share(let source) = state { return source }
        return nil
    }
    #endif

    @discardableResult
    func begin(page: Int, destination: Destination,
               load: @escaping @MainActor (Int) async -> ReaderPageExport?,
               unavailable: @escaping @MainActor () -> Void) -> Task<Void, Never>? {
        guard case .idle = state else { return nil }
        let id = UUID()
        state = .working(id)
        let task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let source = await load(page)
            guard let self, !Task.isCancelled, isWorking(id) else { return }
            guard let source else {
                state = .idle
                work = nil
                unavailable()
                return
            }
            switch destination {
            case .file:
                state = .file(FileRequest(id: id, source: source))
            #if os(iOS)
            case .share:
                state = .share(source)
            case .photos:
                await ReaderPagePhotos.save(source)
                guard isWorking(id) else { return }
                state = .idle
            #endif
            }
            work = nil
        }
        work = task
        return task
    }

    private func isWorking(_ id: UUID) -> Bool {
        if case .working(let active) = state { return active == id }
        return false
    }

    func dismissFilePresentation(_ id: UUID) {
        guard var file, file.id == id, file.isPresented else { return }
        file.isPresented = false
        state = .file(file)
    }

    @discardableResult
    func finishFile(_ id: UUID) -> Bool {
        guard file?.id == id else { return false }
        state = .idle
        return true
    }

    #if os(iOS)
    func finishShare(_ id: UUID) {
        guard share?.id == id else { return }
        state = .idle
    }
    #endif

    func retire() {
        work?.cancel()
        work = nil
        state = .idle
    }
}

/// SwiftUI adapter for the reader session. System presentation callbacks
/// can only update the request whose source was handed to the platform.
struct ReaderPageExportPresentation: ViewModifier {
    let session: ReaderPageExportSession
    let onFileCancellation: () -> Void

    func body(content: Content) -> some View {
        let file = session.file
        let presented = Binding<Bool>(
            get: { session.file?.isPresented ?? false },
            set: { if !$0, let id = file?.id { session.dismissFilePresentation(id) } }
        )
        let document = file.map { ReaderPageExportDocument($0.source) }
        let files = content.fileExporter(isPresented: presented, document: document,
                                         contentTypes: [file?.source.type ?? .image],
                                         defaultFilename: file?.source.basename) { result in
            guard let id = file?.id, session.finishFile(id) else { return }
            if case .failure = result { EhToast.failure("无法存储图片") }
        } onCancellation: {
            guard let id = file?.id, session.finishFile(id) else { return }
            onFileCancellation()
        }
        #if os(iOS)
        let share = session.share
        let shareItem = Binding<ReaderPageExport?>(get: { session.share }, set: {
            if $0 == nil, let id = share?.id { session.finishShare(id) }
        })
        return files.sheet(item: shareItem) { ReaderPageShareSheet(export: $0) }
        #else
        return files
        #endif
    }
}

#if os(iOS)
/// Each provider owns a byte snapshot. Nothing is unlinked on dismissal or
/// aliased to another export while a share extension is still reading it.
struct ReaderPageShareSheet: UIViewControllerRepresentable {
    let export: ReaderPageExport

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let provider = NSItemProvider()
        provider.suggestedName = export.basename
        let bytes = export.bytes
        provider.registerDataRepresentation(forTypeIdentifier: export.type.identifier,
                                            visibility: .all) { receive in
            receive(bytes, nil)
            return nil
        }
        return UIActivityViewController(
            activityItemsConfiguration: UIActivityItemsConfiguration(itemProviders: [provider])
        )
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

@MainActor enum ReaderPagePhotos {
    static func save(_ export: ReaderPageExport) async {
        guard !Task.isCancelled else { return }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard !Task.isCancelled else { return }
        guard status == .authorized || status == .limited else {
            EhToast.failure("无相册访问权限")
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = export.filename
                options.uniformTypeIdentifier = export.type.identifier
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: export.bytes, options: options)
            }
            if !Task.isCancelled { EhToast.success("已保存到相册") }
        } catch {
            if !Task.isCancelled { EhToast.failure("保存到相册失败。可存储到文件。") }
        }
    }
}
#endif
