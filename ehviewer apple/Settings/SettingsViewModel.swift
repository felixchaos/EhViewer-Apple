//
//  SettingsViewModel.swift
//  ehviewer apple
//
//  The work behind settings rows: sign-out, the tag database, the proxy draft,
//  network diagnostics, cache and download-folder maintenance.
//

import SwiftUI
import EhSettings
import EhSpider
import EhDownload
import EhAPI
import EhCookie
#if os(macOS)
import AppKit
#endif

@MainActor
@Observable
final class SettingsViewModel {

    // MARK: Account

    func logout() async {
        await EhCookieManager.shared.signOutAndWait()
        AccountProfileStore.shared.signOut()
        AppSettings.shared.displayName = nil
        AppSettings.shared.userId = nil
        AppSettings.shared.avatar = nil
    }

    // MARK: Tag database

    private(set) var isUpdatingTagDb = false

    var tagDbStatus: String {
        if isUpdatingTagDb { return "正在更新…" }
        let db = EhTagDatabase.shared
        guard db.isLoaded else { return "未加载" }
        if let version = db.version { return "已加载 (\(version.prefix(10)))" }
        return "已加载"
    }

    func updateTagDatabase() async {
        guard !isUpdatingTagDb else { return }
        isUpdatingTagDb = true
        defer { isUpdatingTagDb = false }
        do {
            try await EhTagDatabase.shared.updateDatabase(forceUpdate: true)
            EhToast.success("标签翻译数据库已更新")
        } catch {
            debugLog("[SettingsVM] Failed to update tag database: \(error)")
            EhToast.failure("无法更新标签翻译数据库")
        }
    }

    // MARK: Proxy

    /// Android's proxy summary: `%1$s %2$s:%3$d` for HTTP and SOCKS, else the type name; an
    /// endpoint that is not usable reads as 系统代理, as ProxyPreference.updateSummary does.
    static var proxySummary: String {
        let applied = AppSettings.shared.appliedProxy
        let name = { (mode: Int) in SettingsProxyDialog.types.first { $0.1 == mode }?.0 ?? "系统代理" }
        if applied.usesEndpoint {
            guard (try? applied.validated()) != nil else { return name(ProxySettings.modeSystem) }
            return "\(name(applied.mode)) \(applied.host):\(applied.port)"
        }
        return name(applied.mode)
    }

    // MARK: Network diagnostics

    private(set) var isDiagnosing = false
    private(set) var diagnosisResult = ""

    func runNetworkDiagnostics() {
        guard !isDiagnosing else { return }
        isDiagnosing = true
        diagnosisResult = ""

        Task {
            var results: [String] = []
            let hosts = ["e-hentai.org", "exhentai.org"]
            for host in hosts {
                let hostRef = CFHostCreateWithName(nil, host as CFString).takeRetainedValue()
                var resolved = DarwinBoolean(false)
                CFHostStartInfoResolution(hostRef, .addresses, nil)
                if let addresses = CFHostGetAddressing(hostRef, &resolved)?.takeUnretainedValue() as? [Data],
                   let addr = addresses.first {
                    var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    addr.withUnsafeBytes { ptr in
                        let sockaddr = ptr.bindMemory(to: sockaddr.self).baseAddress!
                        getnameinfo(sockaddr, socklen_t(addr.count), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                    }
                    results.append("✓ \(host) → \(String(cString: hostname))")
                } else {
                    results.append("✗ \(host) DNS 解析失败")
                }
            }

            for host in hosts {
                var request = URLRequest(url: URL(string: "https://\(host)/")!)
                request.timeoutInterval = 10
                request.httpMethod = "HEAD"
                do {
                    let (_, response) = try await URLSession.shared.data(for: request)
                    if let http = response as? HTTPURLResponse {
                        results.append(http.statusCode == 200 || http.statusCode == 302
                                       ? "✓ \(host) HTTPS 连接正常" : "⚠ \(host) HTTP \(http.statusCode)")
                    }
                } catch let error as NSError {
                    switch (error.domain, error.code) {
                    case (NSURLErrorDomain, NSURLErrorTimedOut): results.append("✗ \(host) 连接超时")
                    case (NSURLErrorDomain, NSURLErrorCannotConnectToHost): results.append("✗ \(host) 无法连接")
                    case (NSURLErrorDomain, NSURLErrorSecureConnectionFailed): results.append("✗ \(host) TLS 错误 (可能被阻断)")
                    case (NSURLErrorDomain, NSURLErrorServerCertificateUntrusted): results.append("✗ \(host) 证书不受信任")
                    default: results.append("✗ \(host) 错误: \(error.localizedDescription)")
                    }
                }
            }

            #if os(iOS)
            let proxySettings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]
            if let httpProxy = proxySettings?["HTTPProxy"] as? String, !httpProxy.isEmpty {
                results.append("ℹ 检测到 HTTP 代理: \(httpProxy)")
            }
            #endif

            diagnosisResult = results.joined(separator: "\n")
            isDiagnosing = false
        }
    }

    // MARK: Caches

    private(set) var diskCacheSize = "计算中…"

    static func formattedCacheSize(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }

    func refreshURLCacheUsage() {
        diskCacheSize = Self.formattedCacheSize(Int64(URLCache.shared.currentDiskUsage))
    }

    /// The URL cache and the gallery cache; the reader cache is cleared separately.
    func clearCache() {
        GalleryCache.shared.clearAll()
        URLCache.shared.removeAllCachedResponses()
        refreshURLCacheUsage()
    }

    /// Android `clear_memory_cache`: thumbnails and gallery info, no dialog, no toast.
    func clearMemoryCache() {
        GalleryCache.shared.clearAll()
    }

    // MARK: Download folder maintenance

    private(set) var isRestoring = false
    private(set) var isCleaning = false

    /// Android `restore_download_items`: scans the folder, then toasts the outcome.
    func restoreDownloadItems() async {
        guard !isRestoring, !isCleaning else { return }
        isRestoring = true
        defer { isRestoring = false }
        do {
            let result = try await AppDownloadRuntime.manager.restoreUnregisteredDownloads()
            var details: [String] = []
            if result.restored > 0 { details.append("成功恢复 \(result.restored) 项") }
            if result.unreadable > 0 { details.append("\(result.unreadable) 个目录的下载信息无法读取") }
            if result.failed > 0 { details.append("\(result.failed) 个下载项目未能恢复") }
            EhToast.info(details.isEmpty ? "未找到可恢复下载项" : details.joined(separator: "；"))
        } catch {
            EhToast.failure(Self.maintenanceErrorMessage(error))
        }
    }

    /// Android `clean_redundancy` deletes at once; iOS first lists what it would delete.
    func previewRedundancy() async -> DownloadCleanupPreview? {
        guard !isCleaning, !isRestoring else { return nil }
        isCleaning = true
        defer { isCleaning = false }
        do {
            let preview = try await AppDownloadRuntime.manager.previewUnregisteredDownloadCleanup()
            guard preview.count > 0 else {
                EhToast.info("未发现冗余")
                return nil
            }
            return preview
        } catch {
            EhToast.failure(Self.maintenanceErrorMessage(error))
            return nil
        }
    }

    static func cleanupConfirmation(_ preview: DownloadCleanupPreview) -> String {
        let size = ByteCountFormatter.string(fromByteCount: preview.allocatedBytes, countStyle: .file)
        return "发现 \(preview.count) 个未登记的下载目录（\(size)），确认删除？"
    }

    func confirmCleanRedundancy(_ preview: DownloadCleanupPreview) async {
        guard !isCleaning, !isRestoring else { return }
        isCleaning = true
        defer { isCleaning = false }
        do {
            let result = try await AppDownloadRuntime.manager.cleanUnregisteredDownloads(preview)
            var details = ["完成冗余清理，共清理 \(result.deleted) 项"]
            if result.changed > 0 { details.append("\(result.changed) 个目录已变更，未删除") }
            if result.failed > 0 { details.append("\(result.failed) 个目录未能删除") }
            EhToast.info(details.joined(separator: "；"))
        } catch {
            EhToast.failure(Self.maintenanceErrorMessage(error))
        }
    }

    /// Android `clean_invalid_download`: runs after its confirmation, then toasts the count.
    func cleanInvalidDownloads() async {
        guard !isCleaning, !isRestoring else { return }
        isCleaning = true
        defer { isCleaning = false }
        do {
            let result = try await AppDownloadRuntime.manager.cleanInvalidDownloads()
            var details: [String] = []
            if result.cleaned > 0 { details.append("完成清理 \(result.cleaned) 个下载项") }
            if result.failed > 0 { details.append("\(result.failed) 个下载项未能清理") }
            EhToast.info(details.isEmpty ? "没有需要清空的下载项" : details.joined(separator: "；"))
        } catch {
            EhToast.failure(Self.maintenanceErrorMessage(error))
        }
    }

    private static func maintenanceErrorMessage(_ error: Error) -> String {
        switch error as? DownloadMaintenanceError {
        case .directoryUnavailable: "无法读取下载目录"
        case .directoryChanged: "下载目录已变更，请重新检查"
        case .libraryUnavailable: "无法读取下载记录，未修改文件"
        case nil: "无法完成操作"
        }
    }

    // MARK: Download location (macOS)

    #if os(macOS)
    var downloadPath: String {
        if let path = UserDefaults.standard.string(forKey: "downloadPath"), !path.isEmpty {
            return path
        }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!.appendingPathComponent("download").path
    }

    func chooseDownloadPath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "选择下载目录"
        panel.prompt = "选择"
        if panel.runModal() == .OK, let url = panel.url {
            UserDefaults.standard.set(url.path, forKey: "downloadPath")
        }
    }
    #endif
}
