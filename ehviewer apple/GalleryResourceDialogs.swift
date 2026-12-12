//
//  GalleryResourceDialogs.swift
//  ehviewer apple
//
//  The AlertDialogs behind the detail's 种子, 压缩包 and H@H actions:
//  TorrentDownloadController's 种子 list (dialog_torrent_list.xml), ArchiveListDialogHelper's
//  通过 H@H 下载 list (dialog_archive_list.xml) and ArchiverDownloadDialog's 档案下载
//  (dialog_archiver.xml). Each loads when it opens: a spinner, then the list or a message.
//  Shown in the window layer by GalleryDetailView; a tap outside closes them.
//

import SwiftUI
import EhModels
import EhAPI

/// Which archive dialog the detail's action row opens.
enum GalleryArchivePurpose: String {
    case archive, hath
}

/// dialog_torrent_list.xml / dialog_archive_list.xml: a centred spinner, a centred
/// TextAppearance.Medium message, or the `item_select_dialog` rows, 16dp above and below.
private struct GalleryLoadingList: View {
    enum Phase {
        case loading
        case message(String)
        case rows([String])
    }

    let phase: Phase
    let identifier: String
    let onSelect: (Int) -> Void

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, minHeight: 64)
            case .message(let text):
                Text(verbatim: text)
                    .font(.system(size: 18))
                    .foregroundStyle(EhColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, EhDialogMetrics.padding)
                    .accessibilityIdentifier("\(identifier)-message")
            case .rows(let rows):
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows.indices, id: \.self) { index in
                            Button { onSelect(index) } label: {
                                Text(verbatim: rows[index])
                                    .font(.system(size: EhDialogMetrics.messageSize))
                                    .foregroundStyle(EhColor.textPrimary)
                                    .frame(maxWidth: .infinity, minHeight: EhDialogMetrics.rowHeight,
                                           alignment: .leading)
                                    .padding(.horizontal, EhDialogMetrics.padding)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("\(identifier)-item-\(index)")
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 420)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        // `abc_dialog_padding_top_material` above and below the frame.
        .padding(.vertical, 18)
    }
}

/// TorrentDownloadController.showTorrentList: 种子, one row per torrent with its upload time
/// (`name\n上传时间: posted`), 没有种子 when there are none, the readable error on failure.
/// A row downloads the torrent (Android saves it to Downloads; iOS hands the link to the system).
struct TorrentListDialog: View {
    let gid: Int64
    let token: String
    let torrentUrl: String?
    let onClose: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var torrents: [TorrentInfo]?
    @State private var error: String?

    private var phase: GalleryLoadingList.Phase {
        if let error { return .message(error) }
        guard let torrents else { return .loading }
        if torrents.isEmpty { return .message("没有种子") }
        return .rows(torrents.map { $0.posted.isEmpty ? $0.name : "\($0.name)\n上传时间: \($0.posted)" })
    }

    var body: some View {
        EhAlertDialog(title: "种子", identifier: "gallery-torrent-dialog", onCancel: onClose) {
            GalleryLoadingList(phase: phase, identifier: "gallery-torrent") { index in
                guard let torrent = torrents?[index], let url = URL(string: torrent.url) else { return }
                onClose()
                openURL(url)
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let torrentUrl else { torrents = []; return }
        do {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if let fixture = try await EhOfflineUIFixture.galleryTorrents(gid: gid) {
                torrents = fixture
                return
            }
            #endif
            let result = try await EhAPI.shared.getTorrentList(url: torrentUrl, gid: gid, token: token)
            if !Task.isCancelled { torrents = result }
        } catch {
            if !Task.isCancelled { self.error = EhError.localizedMessage(for: error) }
        }
    }
}

/// ArchiveListDialogHelper: 通过 H@H 下载 with one row per resolution; a row sends it to the
/// account's H@H client and closes (DownloadArchiveListener's toasts report the outcome).
struct HathArchiveDialog: View {
    let gid: Int64
    let token: String
    let archiveUrl: String
    let onClose: () -> Void

    @State private var list: ArchiveListResult?
    @State private var error: String?

    private var phase: GalleryLoadingList.Phase {
        if let error { return .message(error) }
        guard let list else { return .loading }
        if list.archives.isEmpty { return .message("没有压缩包") }
        return .rows(list.archives.map { $0.1 })
    }

    var body: some View {
        EhAlertDialog(title: "通过 H@H 下载", identifier: "gallery-hath-dialog", onCancel: onClose) {
            GalleryLoadingList(phase: phase, identifier: "gallery-hath") { index in
                guard let list, index < list.archives.count else { return }
                let res = list.archives[index].0
                onClose()
                Task { await dispatch(paramOr: list.paramOr, res: res) }
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if let fixture = try EhOfflineUIFixture.galleryHathOptions(gid: gid) {
                list = fixture
                return
            }
            #endif
            let result = try await EhAPI.shared.getArchiveList(url: archiveUrl, gid: gid, token: token)
            if !Task.isCancelled { list = result }
        } catch {
            if !Task.isCancelled { self.error = EhError.localizedMessage(for: error) }
        }
    }

    private func dispatch(paramOr: String, res: String) async {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        guard !EhOfflineUIFixture.enabled else { return }
        #endif
        do {
            try await EhAPI.shared.downloadArchive(gid: gid, token: token, or: paramOr, res: res)
            EhToast.success("开始下载压缩包")
        } catch EhError.noHathClient {
            EhToast.failure("下载压缩包需要 H@H 客户端")
        } catch {
            EhToast.failure("无法下载压缩包")
        }
    }
}

/// ArchiverDownloadDialog (dialog_archiver.xml): 档案下载 with 当前拥有: and two columns, each
/// the cost, the 下载原始档案 / 下载压缩档案 button and the estimated size; a progress bar
/// covers them while loading. The link the server prepares goes to the system browser.
struct ArchiverDialog: View {
    let gid: Int64
    let token: String
    let archiveUrl: String
    let onClose: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var data: ArchiverData?
    @State private var error: String?
    @State private var preparing = false

    var body: some View {
        EhAlertDialog(title: "档案下载", identifier: "gallery-archiver-dialog", onCancel: onClose) {
            VStack(alignment: .leading, spacing: 8) {
                if let error {
                    Text(verbatim: error)
                        .font(.system(size: 18))
                        .foregroundStyle(EhColor.textSecondary)
                        .accessibilityIdentifier("gallery-archiver-message")
                } else {
                    Text(verbatim: "当前拥有:" + (data?.funds ?? ""))
                        .font(.system(size: 18))
                        .foregroundStyle(EhColor.textPrimary)
                    ZStack {
                        HStack(alignment: .top, spacing: 8) {
                            column(.original, cost: data?.originalCost, size: data?.originalSize,
                                   url: data?.originalUrl)
                            column(.resample, cost: data?.resampleCost, size: data?.resampleSize,
                                   url: data?.resampleUrl)
                        }
                        .opacity(data == nil || preparing ? 0 : 1)
                        if data == nil || preparing {
                            ProgressView()
                        }
                    }
                }
            }
            // `dad_top_bottom_bar_arrow_size` (24dp) around the content.
            .padding(EhDialogMetrics.padding)
        }
        .task { await load() }
    }

    private func column(_ kind: ArchiverKind, cost: String?, size: String?, url: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "下载花费:  \(cost ?? "")")
                .font(.system(size: 12))
                .foregroundStyle(EhColor.textSecondary)
            Button {
                guard let url else { return }
                Task { await prepare(kind, formUrl: url) }
            } label: {
                Text(kind.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(EhColor.primary)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(url == nil || preparing)
            .accessibilityIdentifier("gallery-archiver-\(kind.rawValue)")
            Text(verbatim: "预计大小:  \(size ?? "")")
                .font(.system(size: 12))
                .foregroundStyle(EhColor.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func load() async {
        do {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if let fixture = try EhOfflineUIFixture.galleryArchiveOptions(gid: gid) {
                data = fixture
                return
            }
            #endif
            let result = try await EhAPI.shared.getArchiver(url: archiveUrl, gid: gid, token: token)
            if !Task.isCancelled { data = result }
        } catch {
            if !Task.isCancelled { self.error = EhError.localizedMessage(for: error) }
        }
    }

    private func prepare(_ kind: ArchiverKind, formUrl: String) async {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        guard !EhOfflineUIFixture.enabled else { return }
        #endif
        preparing = true
        defer { preparing = false }
        do {
            let link = try await EhAPI.shared.downloadArchiver(
                url: formUrl, referer: archiveUrl, dltype: kind.dltype, dlcheck: kind.dlcheck)
            guard let link, let url = URL(string: link) else {
                EhToast.failure("无法下载压缩包")
                return
            }
            onClose()
            EhToast.success("开始下载压缩包")
            openURL(url)
        } catch {
            EhToast.failure("无法下载压缩包")
        }
    }
}

enum ArchiverKind: String {
    case original, resample

    /// `archiver_dialog_download_original` / `archiver_dialog_download_resample`.
    var title: String {
        switch self {
        case .original: return "下载原始档案"
        case .resample: return "下载压缩档案"
        }
    }

    /// ArchiverDownloadDialog's form values.
    var dltype: String {
        switch self {
        case .original: return "org"
        case .resample: return "res"
        }
    }

    var dlcheck: String {
        switch self {
        case .original: return "Download Original Archive"
        case .resample: return "Download Resample Archive"
        }
    }
}
