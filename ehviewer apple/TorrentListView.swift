//
//  TorrentListView.swift
//  ehviewer apple
//
//  种子列表 — 对齐 Android GalleryDetailScene 的 torrent 对话框
//  上传时间字段来自上游 2026-04-30「种子下载列表添加上传时间」
//

import SwiftUI
import EhModels
import EhAPI

struct TorrentListView: View {
    let gid: Int64
    let token: String
    let torrentUrl: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var torrents: [TorrentInfo] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("读取种子列表…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError {
                    ContentUnavailableView {
                        Label("读不到种子列表", systemImage: "arrow.down.doc")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("重试") { Task { await load() } }
                            .accessibilityIdentifier("gallery-torrent-retry")
                    }
                } else if torrents.isEmpty {
                    ContentUnavailableView(
                        "无种子",
                        systemImage: "arrow.down.doc",
                        description: Text("此画廊无已上传的种子。")
                    )
                } else {
                    List(torrents) { torrent in
                        row(torrent)
                    }
                }
            }
            .navigationTitle("种子")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .accessibilityIdentifier("gallery-torrent-close")
                }
            }
            .task { await load() }
            .overlay(alignment: .bottom) {
                if copied {
                    // Android Toast.
                    Text("链接已复制")
                        .font(.system(size: 14))
                        .foregroundStyle(EhColor.onSnackbar)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(EhColor.snackbar, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .padding(.bottom, 24)
                        .transition(.opacity)
                }
            }
        }
    }

    private func row(_ torrent: TorrentInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(torrent.name)
                .font(.callout)
                .lineLimit(3)

            if !torrent.posted.isEmpty {
                Label(torrent.posted, systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 16) {
                if let url = URL(string: torrent.url) {
                    Button {
                        openURL(url)
                    } label: {
                        Label("下载", systemImage: "arrow.down.circle")
                    }
                    ShareLink(item: url) {
                        Label("分享", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    copy(torrent.url)
                } label: {
                    Label("复制链接", systemImage: "doc.on.doc")
                }
            }
            .font(.caption)
            .buttonStyle(.borderless)
            .labelStyle(.titleAndIcon)
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }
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
            if !Task.isCancelled { loadError = EhError.localizedMessage(for: error) }
        }
    }

    private func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation { copied = false }
        }
    }
}
