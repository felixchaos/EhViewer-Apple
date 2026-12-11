//
//  ArchiveDownloadView.swift
//  ehviewer apple
//
//  归档下载 — 对齐 Android GalleryDetailScene 的「Download Archive」对话框
//  (issue #3「希望增加与原版一样的下载到 h@h 选项卡」)
//
//  H@H 派发与服务器归档由两个独立入口打开。
//

import SwiftUI
import EhModels
import EhAPI

struct ArchiveDownloadView: View {
    enum Purpose: String {
        case archive, hath
        var title: String { self == .archive ? "归档下载" : "H@H 下载" }
    }

    let gid: Int64
    let token: String
    /// 详情页解析出的 archiver_key 链接
    let archiveUrl: String
    let purpose: Purpose

    @Environment(\.dismiss) private var dismiss

    @State private var isLoading = true
    @State private var loadError: String?

    // H@H
    @State private var paramOr = ""
    @State private var resolutions: [ArchiveResolution] = []
    @State private var dispatchingRes: String?
    @State private var hathMessage: HathMessage?

    // Archiver
    @State private var archiver: ArchiverData?
    @State private var preparingKind: ArchiverKind?
    @State private var readyLink: ReadyLink?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("正在载入")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError {
                    ContentUnavailableView {
                        Label("读取失败", systemImage: "archivebox")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("重试") { Task { await load() } }
                    }
                } else {
                    form
                }
            }
            .navigationTitle(purpose.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .accessibilityIdentifier("gallery-archive-close")
                }
            }
            .task { await load() }
            .alert(item: $hathMessage) { message in
                Alert(title: Text(message.title),
                      message: Text(message.body),
                      dismissButton: .default(Text("好")))
            }
            .sheet(item: $readyLink) { link in
                ArchiveLinkSheet(link: link)
            }
        }
    }

    // MARK: - 表单

    private var form: some View {
        Form {
            if purpose == .hath {
                Section {
                    if resolutions.isEmpty {
                        Text("无可用规格")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(resolutions) { item in
                            Button {
                                Task { await dispatchToHath(item) }
                            } label: {
                                HStack {
                                    Text(item.name)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if dispatchingRes == item.res {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "arrow.down.circle")
                                            .foregroundStyle(EhColor.drawableThemePrimary)
                                    }
                                }
                            }
                            .disabled(dispatchingRes != nil || paramOr.isEmpty)
                        }
                    }
                } header: {
                    Text("H@H 下载")
                } footer: {
                    Text("任务将发送至已绑定的 H@H 客户端。")
                }
            } else if let archiver {
                Section {
                    archiverRow(.original, cost: archiver.originalCost, size: archiver.originalSize,
                                url: archiver.originalUrl)
                    archiverRow(.resample, cost: archiver.resampleCost, size: archiver.resampleSize,
                                url: archiver.resampleUrl)
                } header: {
                    Text("归档下载")
                } footer: {
                    if let funds = archiver.funds, !funds.isEmpty {
                        Text("余额：\(funds)")
                    } else {
                        Text("服务器归档可能消耗 GP 或 Credits。")
                    }
                }
            }
        }
    }

    private func archiverRow(_ kind: ArchiverKind, cost: String?, size: String?, url: String?) -> some View {
        Button {
            guard let url else { return }
            Task { await prepareArchive(kind: kind, formUrl: url) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title)
                        .foregroundStyle(url == nil ? .secondary : .primary)
                    let detail = [size, cost].compactMap { $0 }.filter { !$0.isEmpty }
                    Text(detail.isEmpty ? "不可用" : detail.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if preparingKind == kind {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "square.and.arrow.down")
                        .foregroundStyle(EhColor.drawableThemePrimary)
                }
            }
        }
        .disabled(url == nil || preparingKind != nil)
    }

    // MARK: - 数据

    private func load() async {
        isLoading = true
        loadError = nil

        defer { isLoading = false }
        do {
            switch purpose {
            case .hath:
                let list: ArchiveListResult
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if let fixture = try EhOfflineUIFixture.galleryHathOptions(gid: gid) {
                    list = fixture
                } else {
                    list = try await EhAPI.shared.getArchiveList(url: archiveUrl, gid: gid, token: token)
                }
                #else
                list = try await EhAPI.shared.getArchiveList(url: archiveUrl, gid: gid, token: token)
                #endif
                guard !Task.isCancelled else { return }
                paramOr = list.paramOr
                resolutions = list.archives.map { ArchiveResolution(res: $0.0, name: $0.1) }
            case .archive:
                let result: ArchiverData
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if let fixture = try EhOfflineUIFixture.galleryArchiveOptions(gid: gid) {
                    result = fixture
                } else {
                    result = try await EhAPI.shared.getArchiver(url: archiveUrl, gid: gid, token: token)
                }
                #else
                result = try await EhAPI.shared.getArchiver(url: archiveUrl, gid: gid, token: token)
                #endif
                guard !Task.isCancelled else { return }
                archiver = result
            }
        } catch {
            if !Task.isCancelled { loadError = EhError.localizedMessage(for: error) }
        }
    }

    private func dispatchToHath(_ item: ArchiveResolution) async {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        guard !EhOfflineUIFixture.enabled else { return }
        #endif
        dispatchingRes = item.res
        defer { dispatchingRes = nil }
        do {
            try await EhAPI.shared.downloadArchive(gid: gid, token: token, or: paramOr, res: item.res)
            hathMessage = HathMessage(
                title: "已派发",
                body: "「\(item.name)」已提交至 H@H 客户端。下载完成后可在客户端目录查看。"
            )
        } catch EhError.noHathClient {
            hathMessage = HathMessage(
                title: "未绑定 H@H 客户端",
                body: "须在 E-Hentai 网站绑定 H@H 客户端。"
            )
        } catch {
            hathMessage = HathMessage(title: "派发失败", body: EhError.localizedMessage(for: error))
        }
    }

    private func prepareArchive(kind: ArchiverKind, formUrl: String) async {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        guard !EhOfflineUIFixture.enabled else { return }
        #endif
        preparingKind = kind
        defer { preparingKind = nil }
        do {
            let link = try await EhAPI.shared.downloadArchiver(
                url: formUrl,
                referer: archiveUrl,
                dltype: kind.dltype,
                dlcheck: kind.dlcheck
            )
            if let link, !link.isEmpty {
                readyLink = ReadyLink(url: link, title: kind.title)
            } else {
                hathMessage = HathMessage(title: "未取得下载链接", body: "服务器未返回下载链接。")
            }
        } catch {
            hathMessage = HathMessage(title: "请求失败", body: EhError.localizedMessage(for: error))
        }
    }
}

// MARK: - 附属类型

struct ArchiveResolution: Identifiable, Hashable {
    /// 表单里的 res 值 (如 "780x")
    let res: String
    /// 展示名 (如 "780x · 12 MB")
    let name: String
    var id: String { res }
}

enum ArchiverKind: String, Identifiable {
    case original, resample
    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "原始档案"
        case .resample: return "重采样档案"
        }
    }

    /// 对齐 Android ArchiverDownloadDialog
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

struct HathMessage: Identifiable {
    let id = UUID()
    let title: String
    let body: String
}

struct ReadyLink: Identifiable {
    let id = UUID()
    let url: String
    let title: String
}

/// 拿到直链后的落地方式
///
/// 归档是服务端现打的 zip，App 内下载下来也没有解压和文件管理界面，
/// 所以交给系统：用浏览器下载能直接存进「文件」，或者分享给别的 App。
private struct ArchiveLinkSheet: View {
    let link: ReadyLink

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(link.url)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                } header: {
                    Text("下载链接已就绪")
                } footer: {
                    Text("链接有有效期。可在浏览器下载并存入「文件」。")
                }

                Section {
                    if let url = URL(string: link.url) {
                        Button {
                            openURL(url)
                            dismiss()
                        } label: {
                            Label("在浏览器中下载", systemImage: "safari")
                        }

                        ShareLink(item: url) {
                            Label("分享链接", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .navigationTitle(link.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
