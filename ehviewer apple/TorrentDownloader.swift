//
//  TorrentDownloader.swift
//  ehviewer apple
//
//  DownloadTorrentManager: a torrent picked in the detail's 种子 dialog is saved as
//  `<name>.torrent` in the torrent folder and its progress reported to the status dialog
//  (TorrentDownloadController.showTorrentDownloadDialog). Android writes to
//  Download/Ehviewer/Torrent; here it is Documents/Torrent, which the Files app shows under
//  the app (UIFileSharingEnabled). The request goes through EhAPI, with the site's cookies.
//

import Foundation
import EhAPI
import EhModels
import EhSettings

/// TorrentDownloadMessage, as the status dialog shows it.
struct TorrentDownloadStatus: Equatable {
    enum Phase: Equatable {
        /// `progress < 100`: the spinner and "N%".
        case progress(Int)
        /// `progress == 100`: 状态: 已完成 with 打开目录.
        case finished
        /// `failed`: 状态: 失败 with 再试一次.
        case failed
    }

    /// `<torrent name>.torrent`.
    let name: String
    /// The saved file; nil after a failed request.
    let file: URL?
    /// What 路径: shows. A failed request reports its URL there, as onFailure sends it.
    let path: String
    var phase: Phase
}

@MainActor
final class TorrentDownloader {
    static let shared = TorrentDownloader(directory: AppConfig.documentsDir.appendingPathComponent("Torrent", isDirectory: true),
                                          fetch: TorrentDownloader.fetchFromSite)

    /// Where 打开目录 goes.
    let directory: URL
    private let fetch: (URL) async throws -> Data
    /// EhApplication.torrentList: the URLs being downloaded.
    private(set) var inFlight: Set<String> = []

    init(directory: URL, fetch: @escaping (URL) async throws -> Data) {
        self.directory = directory
        self.fetch = fetch
    }

    /// The saved file of a torrent. A name is one path component, never a folder.
    func file(for torrent: TorrentInfo) -> URL {
        let safe = torrent.name.map { "/:\0".contains($0) ? "_" : $0 }
        let name = String(safe).trimmingCharacters(in: .whitespacesAndNewlines)
        return directory.appendingPathComponent((name.isEmpty ? "torrent" : name) + ".torrent", isDirectory: false)
    }

    /// downLoadPlanB + DownloadTorrentManager.download. False when the same torrent is still
    /// downloading (the caller says 正在下载…… 请稍后再试). An existing file reports done at once.
    @discardableResult
    func download(_ torrent: TorrentInfo, update: @escaping @MainActor (TorrentDownloadStatus) -> Void) -> Bool {
        guard !inFlight.contains(torrent.url) else { return false }
        let file = file(for: torrent)
        let path = Self.displayPath(of: file, in: directory)
        if FileManager.default.fileExists(atPath: file.path) {
            update(TorrentDownloadStatus(name: file.lastPathComponent, file: file, path: path, phase: .finished))
            return true
        }
        inFlight.insert(torrent.url)
        update(TorrentDownloadStatus(name: file.lastPathComponent, file: file, path: path, phase: .progress(0)))
        Task {
            defer { inFlight.remove(torrent.url) }
            do {
                guard let url = URL(string: torrent.url) else { throw EhError.invalidUrl }
                let data = try await fetch(url)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                update(TorrentDownloadStatus(name: file.lastPathComponent, file: file, path: path, phase: .finished))
            } catch {
                update(TorrentDownloadStatus(name: file.lastPathComponent, file: nil, path: torrent.url, phase: .failed))
            }
        }
        return true
    }

    /// Android shows the absolute path in public storage. The sandbox path means nothing on
    /// iOS: the Files app shows the folder as `<app>/Torrent`.
    static func displayPath(of file: URL, in directory: URL) -> String {
        #if os(iOS)
        let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? ""
        let folder = directory.lastPathComponent
        return [app, folder, file.lastPathComponent].filter { !$0.isEmpty }.joined(separator: "/")
        #else
        return file.path
        #endif
    }

    private static func fetchFromSite(_ url: URL) async throws -> Data {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled { return try await EhOfflineUIFixture.torrentFile(url) }
        #endif
        return try await EhAPI.shared.downloadTorrent(url: url)
    }
}
