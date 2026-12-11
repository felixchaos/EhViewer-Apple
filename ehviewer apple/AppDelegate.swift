//
//  AppDelegate.swift
//  ehviewer apple
//
//  iOS App Delegate — 注册后台任务和窗口生命周期
//

#if os(iOS)
import UIKit
import EhDownload
import EhSettings

class AppDelegate: NSObject, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled { return true }
        #endif
        guard !EhUnitTestHost.isOffline else { return true }
        BackgroundDownloadManager.shared.registerBackgroundTasks()
        // The queue belongs to the application, not any individual scene.
        // UIApplication posts these even with SwiftUI's scene lifecycle.
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(recoverForegroundDownloads),
                           name: UIApplication.didBecomeActiveNotification, object: application)
        center.addObserver(self, selector: #selector(scheduleBackgroundDownloads),
                           name: UIApplication.didEnterBackgroundNotification, object: application)
        return true
    }

    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        DownloadNotificationInbox.shared.discard(sceneIDs: Set(sceneSessions.map(\.persistentIdentifier)))
    }

    @objc private func recoverForegroundDownloads(_ notification: Notification) {
        Task { await AppDownloadRuntime.manager.recoverForegroundQueue() }
    }

    @objc private func scheduleBackgroundDownloads(_ notification: Notification) {
        BackgroundDownloadManager.shared.scheduleBackgroundDownload()
    }

    /// 屏幕旋转控制 (对齐 Android Settings.KEY_SCREEN_ROTATION)
    /// 0=跟随系统, 1=竖屏锁定, 2=横屏锁定
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        ScreenRotationPolicy.mask(for: ReaderPresence.shared.effectiveRotation,
                                  on: window?.traitCollection.userInterfaceIdiom ?? UIDevice.current.userInterfaceIdiom)
    }
}
#endif
