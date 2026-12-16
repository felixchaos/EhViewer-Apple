//
//  ehviewer_appleApp.swift
//  ehviewer apple
//
//  EhViewer for Apple platforms — E-Hentai/ExHentai gallery browser
//

import SwiftUI
import UserNotifications
import EhDownload
import EhSpider
import EhSettings
import EhDatabase
import EhCookie
#if os(iOS)
import UIKit
#endif

/// An opt-in for simulator-hosted unit tests, not for UI tests or installed apps.
enum EhUnitTestHost {
    static let isOffline: Bool = {
        #if targetEnvironment(simulator)
        let environment = ProcessInfo.processInfo.environment
        return environment["EH_OFFLINE_UNIT_TEST_HOST"] == "1" &&
            (environment["XCTestConfigurationFilePath"] != nil ||
             NSClassFromString("XCTestCase") != nil)
        #else
        return false
        #endif
    }()
}

@main
struct EhViewerApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    #endif

    init() {
        EhDiagnostics.start()
        // The page engine's start-up and per-page lines go to the device log.
        SpiderQueenRegistry.shared.setLogHandler { EhDiagnostics.log($0) }
        // Queens preload no further than this device's reader keeps decoded pages for.
        SpiderQueenRegistry.shared.setPreloadLimit(ReaderViewModel.platformPreloadBudget)
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            EhOfflineUIFixture.seed()
            EhOfflineUIFixture.installSpiderSite()
            Task { @MainActor in EhEventPane.shared.startAtLaunch() }
            return
        }
        #endif
        guard !EhUnitTestHost.isOffline else { return }

        // ⚠️ 必须是启动时的第一件事：把钥匙串里的登录凭据同步放回 Cookie 罐。
        //
        // 认证 Cookie 现在是会话 Cookie（不落盘），进程重启后罐子里是空的，
        // 全靠这一步补回来。而项目里有好几处（RootView.init 判断登录态、
        // GalleryActionService.siteBaseURL 选站点）是直接读 HTTPCookieStorage 的，
        // 只要它们跑在恢复之前，看到的就是「未登录」。
        // 放在 App.init 的最前面，才能保证所有这些读取都在它之后。
        EhCookieManager.shared.ensureCredentialsRestored()
        // 配置全局 URLCache (对标 Android Conaco 320MB 磁盘缓存)
        // AsyncImage 和所有使用 URLSession.shared 的代码都会受益
        URLCache.shared = URLCache(
            memoryCapacity: 20 * 1024 * 1024,     // 20MB 内存
            diskCapacity: 320 * 1024 * 1024,       // 320MB 磁盘
            directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("url_cache")
        )

        // SplashActivity: 显示E站事件 asks news.php for the event pane, after the first frame.
        Task { @MainActor in EhEventPane.shared.startAtLaunch() }

        // 初始化 SpiderDen 图片缓存
        SpiderDen.initialize()
        CrashLogRecorder.apply(enabled: AppSettings.shared.saveCrashLog)

        // 数据库维护: 每 7 天自动 VACUUM + WAL checkpoint (V-05 修复)
        // ⚠️ 关键修复: 延迟 10 秒再执行维护，避免 VACUUM 持有 DatabaseQueue 串行锁
        // 阻塞主线程的数据库读取 (ContinueReadingCard 等)，导致白屏 + 闪退
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(10))
            EhDatabase.shared.performMaintenanceIfNeeded()
        }

        // 注意: 后台任务注册由 AppDelegate.didFinishLaunchingWithOptions 负责
        // 不要在此处重复调用, BGTaskScheduler 对同一 identifier 注册两次会崩溃

        // 设置通知代理
        UNUserNotificationCenter.current().delegate = DownloadNotificationService.shared

        // System delivery permission never gates the internal download bridge.
        Task { @MainActor in
            // 把本地设置同步成服务端的 uconfig Cookie
            // (图片分辨率 / 排除语言 / 排除命名空间 / 默认分类 / 预览尺寸都靠它生效)
            EhConfigSync.apply()

            #if os(iOS)
            _ = DownloadLiveActivityManager.shared // Dismiss activities orphaned by the previous process.
            #endif

            _ = await DownloadNotificationService.shared.requestAuthorization()
        }
        
        // 标签数据库自动更新 (对齐 Android MainActivity.onCreate -> EhTagDatabase.update(this))
        Task.detached(priority: .background) {
            do {
                try await EhTagDatabase.shared.updateDatabase(forceUpdate: false)
                await MainActor.run { debugLog("[EhTagDatabase] Auto-update check completed") }
            } catch {
                await MainActor.run { debugLog("[EhTagDatabase] Auto-update failed: \(error)") }
            }
        }

        // App 更新检查 (对齐 Android AppUpdater — 启动后延迟 3 秒，24 小时间隔)
        Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(3))
            await AppUpdateChecker.shared.checkOnLaunchIfNeeded()
        }
    }

    @ViewBuilder private var defaultRoot: some View {
        if EhUnitTestHost.isOffline { Color.clear }
        else { RootView() }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if EhOfflineUIFixture.enabled {
                    Group {
                        if EhOfflineUIFixture.inlineStartupLogin || EhOfflineUIFixture.startupSiteFlow || EhOfflineUIFixture.reauthenticationFlow {
                            RootView()
                        } else if EhOfflineUIFixture.readerEnabled {
                            EhOfflineReaderFixtureHost()
                        } else {
                            let paneWidth = ProcessInfo.processInfo.environment["EH_FIXTURE_PANE_WIDTH"]
                                .flatMap(Int.init)
                                .flatMap { (320...1200).contains($0) ? CGFloat($0) : nil }
                            let workspace = MainTabView().ehToastHost()
                            if let paneWidth {
                                // Exercise the production width breakpoints on a
                                // native tablet without changing the system window.
                                // Its metrics are the pane's, as in a split-view window.
                                workspace.frame(width: paneWidth).clipped().ehWindowMetricsRoot()
                            } else {
                                workspace
                            }
                        }
                    }
                    .ehAppAppearance()
                } else {
                    defaultRoot
                }
                #else
                defaultRoot
                #endif
            }
            // A ZIP or CBZ opened from another app (CFBundleDocumentTypes).
            .onOpenURL { url in IncomingArchiveInbox.shared.submit(url) }
            // Android's width-dependent dimensions for this window (EhWindowMetrics).
            .ehWindowMetricsRoot()
            .task {
                guard !EhUnitTestHost.isOffline else { return }
                GalleryStatusCache.shared.activate()
            }
            #if os(iOS)
            .modifier(ScreenRotationSceneBridge())
            .modifier(SwitcherPrivacySceneBridge())
            .background { EhDiagnosticsProbe(name: "rootProbe").ignoresSafeArea().allowsHitTesting(false) }
            #endif
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 750)
        .commands { MacWorkspaceCommands() }
        #endif

        #if os(macOS)
        Settings {
            SettingsView()
                .frame(minWidth: 400, minHeight: 300)
        }
        #endif
    }
}

// MARK: - Navigation Notifications

extension Notification.Name {
    /// 标签搜索 (对齐 Android: onTagClick → mUrlBuilder.set(tag) → mHelper.refresh())
    static let tagSearchRequested = Notification.Name("tagSearchRequested")
    /// 磁盘空间不足，所有下载已暂停
    static let ehDiskFull = Notification.Name("ehDiskFull")
    /// 全局错误展示 (GlobalErrorBoundary 监听)
    static let ehGlobalError = Notification.Name("ehGlobalError")
}
