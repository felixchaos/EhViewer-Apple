//
//  SettingsAdvancedPage.swift
//  ehviewer apple
//
//  Android AdvancedFragment (res/xml/advanced_settings.xml), in its order.
//

import SwiftUI
import EhSettings
import EhAPI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct SettingsAdvancedPage: View {
    @Bindable private var settings = AppSettings.shared
    @State private var vm = SettingsViewModel()
    @State private var showsLogExport = false
    @State private var showsBackupImporter = false
    @State private var backupImportMessage: String?
    @State private var proxySummary = SettingsViewModel.proxySummary
    @Environment(\.ehDialogs) private var dialogs
    @Environment(\.openURL) private var openURL
    private var readerCache: ReaderCacheMaintenance { .shared }
    #if os(iOS)
    @State private var shareAnchor = SettingsShareAnchor()
    #endif

    var body: some View {
        VStack(spacing: 0) {
            EhSwitchPreference(title: "解析失败时保存页面内容", summary: "页面内容可能含有隐私敏感信息",
                               isOn: $settings.saveParseErrorBody)
            EhSwitchPreference(title: "应用崩溃时保存错误日志", summary: "错误日志可以帮助开发者修正问题",
                               isOn: Binding(get: { settings.saveCrashLog }, set: { enabled in
                                   settings.saveCrashLog = enabled
                                   CrashLogRecorder.apply(enabled: enabled)
                               }),
                               identifier: "settings-save-crash-log")
                .ehPreferenceDivider()
            // Android's summary names external storage; the iOS log stays in the app until shared.
            EhPreference(title: "导出日志", summary: "保存日志以便分享", identifier: "settings-dump-log") {
                showsLogExport = true
            }
            .ehPreferenceDivider()
            // 清除画廊下载路径缓存 is not ported: iOS derives each gallery's folder from its gid
            // and title and keeps no path cache, so the row would have nothing to clear.
            EhPreference(title: "清理内存缓存", summary: "清理缩略图、画廊信息的内存缓存",
                         identifier: "settings-clear-memory-cache") { vm.clearMemoryCache() }
                .ehPreferenceDivider()
            caches
            language
            network
            data
        }
        .ehActivity(isPresented: $showsLogExport) { LogExportView() }
    }

    // MARK: 阅读缓存大小 (+ iOS cache rows)

    @ViewBuilder
    private var caches: some View {
        let sizes = Array(Set([40, 80, 160, 320, 640, settings.readCacheSize])).sorted()
        EhListPreference(
            title: "阅读缓存大小",
            entries: sizes.map { ("\($0) MB", $0) },
            selection: Binding(get: { settings.readCacheSize }, set: { size in
                guard size != settings.readCacheSize else { return }
                settings.readCacheSize = size
                readerCache.capacityDidChange()
            }),
            identifier: "settings-reader-cache-capacity"
        )
        .ehPreferenceDivider()
        // iOS: what the reader cache holds, and clearing it.
        EhPreference(title: "阅读缓存已用", summary: readerCacheUsage,
                     summaryIdentifier: "settings-reader-cache-usage")
            .ehPreferenceDivider()
            .task {
                vm.refreshURLCacheUsage()
                readerCache.requestMeasurement()
            }
        EhPreference(title: "清空阅读缓存",
                     summary: readerCache.clearStatus == .failed ? "无法清空阅读缓存。" : "再次阅读时复用缓存，超出上限时先清除最旧图片",
                     identifier: "settings-clear-reader-cache",
                     enabled: readerCache.clearStatus != .clearing,
                     action: readerCache.requestClear)
            .ehPreferenceDivider()
        EhPreference(title: "清除磁盘缓存", summary: "已用 \(vm.diskCacheSize)",
                     identifier: "settings-clear-disk-cache") { vm.clearCache() }
            .ehPreferenceDivider()
    }

    private var readerCacheUsage: String {
        switch readerCache.usage {
        case .loading: "计算中…"
        case .unavailable: "无法读取"
        case .bytes(let count): SettingsViewModel.formattedCacheSize(count)
        }
    }

    // MARK: App 界面语言

    /// iOS sets an app's language in the system Settings app; the row opens it there.
    @ViewBuilder
    private var language: some View {
        let code = Bundle.main.preferredLocalizations.first ?? "zh-Hans"
        let name = Locale.current.localizedString(forIdentifier: code) ?? code
        #if os(iOS)
        EhPreference(title: "App 界面语言", summary: name, identifier: "settings-app-language") {
            openURL(URL(string: UIApplication.openSettingsURLString)!)
        }
        .ehPreferenceDivider()
        #else
        EhPreference(title: "App 界面语言", summary: name)
            .ehPreferenceDivider()
        #endif
    }

    // MARK: 代理, hosts, DoH, 域名前置

    @ViewBuilder
    private var network: some View {
        // `appliedProxy` is not observable: the page re-reads it when the dialog applies one.
        EhPreference(title: "代理", summary: proxySummary, identifier: "settings-proxy") {
            dialogs?.present(SettingsProxyDialog { proxySummary = SettingsViewModel.proxySummary })
        }
        .ehPreferenceDivider()
        EhSwitchPreference(title: "内置e-hentai hosts.txt", summary: "应用提供的主机到IP的映射\n可被自定义 hosts.txt 覆盖",
                           isOn: $settings.builtInHosts)
            .ehPreferenceDivider()
        EhSwitchPreference(title: "内置exhentai hosts.txt", summary: "应用提供的主机到IP的映射\n可被自定义 hosts.txt 覆盖",
                           isOn: $settings.builtExHosts)
            .ehPreferenceDivider()
        EhPreferenceLink(title: "自定义 hosts.txt", summary: "将主机名称映射到相应的IP地址\n可覆盖内置 hosts.txt",
                         route: .hosts, identifier: "settings-custom-hosts")
            .ehPreferenceDivider()
        EhSwitchPreference(title: "安全 DNS（DoH）", summary: "解决某些地区的 DNS 污染问题", isOn: $settings.dnsOverHttps)
            .ehPreferenceDivider()
        EhSwitchPreference(title: "域名前置", summary: "绕过 SNI 封锁", isOn: $settings.domainFronting)
            .ehPreferenceDivider()
        // iOS: checks DNS and HTTPS to both sites.
        EhPreference(title: "网络诊断",
                     summary: vm.isDiagnosing ? "正在检查…" : (vm.diagnosisResult.isEmpty ? "检查 DNS 与 HTTPS 连接" : vm.diagnosisResult),
                     identifier: "settings-network-diagnostics", enabled: !vm.isDiagnosing) {
            vm.runNetworkDiagnostics()
        }
        .ehPreferenceDivider()
    }

    // MARK: 导出数据, 导入数据

    /// Android exports and imports its database. iOS imports that export (local favourites
    /// and history); it cannot write one, so 导出数据 is not ported. Apple's own settings
    /// backup sits next to it.
    @ViewBuilder
    private var data: some View {
        AndroidLibraryImportControl()
            .ehPreferenceDivider()
        #if os(iOS)
        EhPreference(title: "导出 Apple 端设置", summary: "保存为 JSON 文件，可在其他设备导入",
                     identifier: "settings-backup-share") {
            if !shareAnchor.shareSettingsBackup() {
                EhToast.failure("无法导出设置")
            }
        }
        .background(SettingsShareAnchorView(anchor: shareAnchor))
        .ehPreferenceDivider()
        #else
        EhPreference(title: "导出 Apple 端设置", summary: "保存为 JSON 文件，可在其他设备导入",
                     identifier: "settings-backup-share") { exportSettingsBackup() }
            .ehPreferenceDivider()
        #endif
        EhPreference(title: "导入 Apple 端设置", summary: backupImportMessage ?? "从 JSON 文件恢复设置",
                     identifier: "settings-backup-import") {
            backupImportMessage = nil
            showsBackupImporter = true
        }
        .ehPreferenceDivider()
        .fileImporter(isPresented: $showsBackupImporter, allowedContentTypes: [.json],
                      allowsMultipleSelection: false) { handleBackupImport($0) }
    }

    #if os(macOS)
    private func exportSettingsBackup() {
        do {
            let json = try SettingsBackup.exportJSON(from: .standard)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "ehviewer_settings.json"
            panel.title = "导出设置"
            if panel.runModal() == .OK, let url = panel.url {
                try json.write(to: url, options: .atomic)
            }
        } catch {
            EhToast.failure("无法导出设置")
        }
    }
    #endif

    private func handleBackupImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        guard url.startAccessingSecurityScopedResource() else {
            backupImportMessage = "无法访问所选备份文件，未更改任何设置。"
            return
        }
        defer { url.stopAccessingSecurityScopedResource() }

        do {
            let data = try Data(contentsOf: url)
            let previousReadCacheSize = settings.readCacheSize
            let previousSite = GallerySiteSession.requestedSite
            #if os(iOS)
            let previousLiveActivity = settings.showLiveActivity
            #endif
            let report = try SettingsBackup.restoreAppJSON(data)
            #if os(iOS)
            if previousLiveActivity && !settings.showLiveActivity {
                DownloadNotificationBridge.reconcileLiveActivityPreference()
            }
            #endif
            var message: String
            if report.appliedCount > 0 {
                GallerySiteSession.reconcileRestoredSettings(previousSite: previousSite)
                if previousReadCacheSize != settings.readCacheSize { readerCache.capacityDidChange() }
                CrashLogRecorder.apply(enabled: settings.saveCrashLog)
                message = "已导入 \(report.appliedCount) 项设置。"
            } else {
                message = "没有可恢复的设置，未更改现有设置。"
            }
            if report.skippedObsoleteMediaScan { message += "\n已跳过 Apple 端不支持的媒体扫描设置。" }
            if report.skippedUnknownCount > 0 { message += "\n已跳过 \(report.skippedUnknownCount) 个无法识别的字段。" }
            backupImportMessage = message
        } catch SettingsBackup.RestoreError.invalidValue(_) {
            backupImportMessage = "备份含无效设置值。现有设置未更改。"
        } catch {
            backupImportMessage = "无法读取有效的 Apple 设置备份，未更改任何设置。"
        }
    }
}

// MARK: - Proxy dialog

/// ProxyPreference's dialog (`preference_dialog_proxy`): a type spinner, 主机或 IP and 端口.
/// All four of Android's types: 直接连接 ignores the system proxy settings,
/// 系统代理 follows them, HTTP and SOCKS route through the endpoint (ProxySettings).
/// 确定 applies the proxy, which the network layer validates; 取消 discards the draft.
struct SettingsProxyDialog: View {
    let onApplied: () -> Void
    @State private var mode = AppSettings.shared.appliedProxy.mode
    @State private var host = AppSettings.shared.appliedProxy.host
    @State private var port = AppSettings.shared.appliedProxy.port == 0 ? "" : String(AppSettings.shared.appliedProxy.port)
    @State private var hostError: String?
    @State private var portError: String?
    @State private var applyError: String?
    @State private var isApplying = false
    @Environment(\.ehDialogs) private var dialogs

    /// `proxy_types`, in Android's order; the values are the stored Apple modes.
    static let types = [("直接连接", ProxySettings.modeDirect), ("系统代理", ProxySettings.modeSystem),
                        ("HTTP", ProxySettings.modeHTTP), ("SOCKS", ProxySettings.modeSOCKS)]
    private var types: [(String, Int)] { Self.types }
    private var usesEndpoint: Bool { ProxySettings(mode: mode).usesEndpoint }

    var body: some View {
        EhAlertDialog(title: "代理", buttons: [
            EhDialogButton("取消", identifier: "settings-proxy-cancel"),
            EhDialogButton("确定", identifier: "settings-proxy-ok", dismisses: false) { apply() },
        ]) {
            VStack(alignment: .leading, spacing: 12) {
                EhSpinner(options: types.map { (value: $0.1, title: $0.0) }, selection: $mode,
                          identifier: "settings-proxy-type", label: "代理类型")
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                field("主机或 IP", text: $host, error: hostError, identifier: "settings-proxy-host", numeric: false)
                field("端口", text: $port, error: portError, identifier: "settings-proxy-port", numeric: true)
                if let applyError {
                    Text(applyError)
                        .font(.system(size: 12))
                        .foregroundStyle(EhColor.danger)
                }
            }
            .disabled(isApplying)
            .padding(.horizontal, 24)
            .padding(.top, 8)
        }
    }

    /// A Material text field: hint text over an underline that turns accent when focused,
    /// the error under it in red.
    private func field(_ hint: String, text: Binding<String>, error: String?, identifier: String,
                       numeric: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(hint, text: text)
                .font(.system(size: 16))
                .foregroundStyle(EhColor.textPrimary)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(numeric ? .numberPad : .URL)
                #endif
                .accessibilityIdentifier(identifier)
            Rectangle()
                .fill(error == nil ? EhColor.accent : EhColor.danger)
                .frame(height: 1)
            if let error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(EhColor.danger)
            }
        }
        .opacity(usesEndpoint ? 1 : 0.38)
        .disabled(!usesEndpoint)
    }

    private func apply() {
        hostError = nil
        portError = nil
        applyError = nil
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let portValue = Int(port.trimmingCharacters(in: .whitespacesAndNewlines))
        if usesEndpoint {
            if trimmedHost.isEmpty { hostError = "文本为空" }
            if !(1...65535).contains(portValue ?? 0) { portError = "无效的端口" }
            guard hostError == nil, portError == nil else { return }
        }
        isApplying = true
        Task {
            defer { isApplying = false }
            do {
                try await EhAPI.shared.applyProxySettings(ProxySettings(mode: mode, host: trimmedHost,
                                                                       port: portValue ?? 0))
                dialogs?.dismiss()
                onApplied()
                EhToast.success("代理设置已应用。")
            } catch {
                applyError = "手动代理需要有效地址和 1–65535 范围内的端口。"
            }
        }
    }
}

// MARK: - Share anchor

#if os(iOS)
/// The share sheet belongs to the row's own window (never the first connected scene, which
/// may be another window on iPad) and points at the row.
@MainActor
final class SettingsShareAnchor {
    fileprivate weak var view: UIView?

    /// Writes the settings JSON to a temporary folder and shares it. False if it cannot.
    func shareSettingsBackup() -> Bool {
        guard let view, let window = view.window,
              var presenter = window.rootViewController else { return false }
        while let next = presenter.presentedViewController { presenter = next }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("settings-backup-\(UUID().uuidString)", isDirectory: true)
        let file = folder.appendingPathComponent("ehviewer_settings.json")
        do {
            let snapshot = try SettingsBackup.exportJSON(from: .standard)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            try snapshot.write(to: file, options: .atomic)
        } catch {
            try? fm.removeItem(at: folder)
            return false
        }
        let activity = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = view
        activity.popoverPresentationController?.sourceRect = view.bounds
        activity.completionWithItemsHandler = { _, _, _, _ in try? fm.removeItem(at: folder) }
        presenter.present(activity, animated: true)
        return true
    }
}

struct SettingsShareAnchorView: UIViewRepresentable {
    let anchor: SettingsShareAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        anchor.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        anchor.view = view
    }
}
#endif
