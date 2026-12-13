//
//  IncomingArchive.swift
//  ehviewer apple
//
//  GalleryActivity's ACTION_VIEW intent filters: a ZIP or CBZ opened from another app (Files,
//  a share sheet's 打开方式) goes straight to the reader. Android reads the archive in place
//  (ArchiveGalleryProvider). The reader here reads a gallery folder only, so the archive is
//  imported first, exactly as 下载's 导入本地压缩包 does, and that gallery opened; opening
//  the same file again reopens it instead of importing it twice. RAR and 7z are not read.
//

import Foundation
import EhDownload
import EhModels
import EhSettings

/// The archive the system handed over, until the workspace can open it (after the lock
/// screen or sign-in, for one).
@MainActor
@Observable
final class IncomingArchiveInbox {
    static let shared = IncomingArchiveInbox()

    private(set) var pending: URL?

    /// The document types Info.plist declares: a local ZIP or CBZ file.
    nonisolated static func accepts(_ url: URL) -> Bool {
        url.isFileURL && !url.hasDirectoryPath && ["zip", "cbz"].contains(url.pathExtension.lowercased())
    }

    /// onOpenURL. Anything else (a gallery link, another file type) is not an archive.
    @discardableResult
    func submit(_ url: URL) -> Bool {
        guard Self.accepts(url) else { return false }
        pending = url
        return true
    }

    func take() -> URL? {
        defer { pending = nil }
        return pending
    }
}

/// DownloadArchiveImporter: one archive becomes one unlabelled download, remembered as an
/// archive import (📦) with the file it came from (本地导入信息).
@MainActor
enum LocalArchiveImport {
    static func importArchive(_ url: URL, defaults: UserDefaults = .standard) async throws -> GalleryInfo {
        // The importer holds the security-scoped access while it reads.
        let gallery = try await AppDownloadRuntime.manager.importImageArchive(url)
        var archives = DownloadsImportedArchives.load(from: defaults)
        archives.insert(gallery.gid)
        DownloadsImportedArchives.save(archives, to: defaults)
        DownloadsImportSources.record(url, for: gallery.gid, in: defaults)
        return gallery
    }

    /// The download already made from this very file, if it is still in 下载.
    static func existingImport(of url: URL, among tasks: [DownloadTask],
                               defaults: UserDefaults = .standard) -> GalleryInfo? {
        let gids = Set(DownloadsImportSources.gids(for: url, in: defaults))
        return tasks.first { gids.contains($0.gallery.gid) }?.gallery
    }

    /// A copy the system placed in Documents/Inbox for this app; it is ours to remove once
    /// imported, or it would stay in the Files app.
    static func isInboxCopy(_ url: URL, documents: URL = AppConfig.documentsDir) -> Bool {
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true).standardizedFileURL.path
        return url.standardizedFileURL.path.hasPrefix(inbox + "/")
    }

    /// The gallery to read, or nil after a failure (already reported in a toast).
    static func prepare(_ url: URL) async -> GalleryInfo? {
        let tasks = await AppDownloadRuntime.manager.getAllTasks()
        if let existing = existingImport(of: url, among: tasks) { return existing }
        EhToast.info("正在处理压缩包…")
        do {
            let gallery = try await importArchive(url)
            if isInboxCopy(url) { try? FileManager.default.removeItem(at: url) }
            return gallery
        } catch is CancellationError {
            return nil
        } catch {
            EhToast.failure(DownloadsSceneModel.importFailureText(error, kind: .archive))
            return nil
        }
    }
}
