//
//  RootView.swift
//  ehviewer apple
//
//  Root navigation: Warning → Security → SiteSelection → Login → Main app
//

import SwiftUI
import Combine
import EhSettings
import EhModels
import EhAPI
import EhCookie
#if os(iOS)
import EhDownload
#endif

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// 根视图: 引导流程控制器
/// 流程: 18+警告 → 安全认证 → 站点选择 → 登录检查 → 主界面
struct RootView: View {
    @State private var flowStep: StartupGate.Step
    @State private var startupGate: StartupGate
    @State private var accountFollowUp: AccountFollowUp?
    @State private var completedAccountFollowUp: AccountFollowUp?

    private struct AccountFollowUp: Equatable {
        let memberID: String
        let revision: EhCookieManager.SessionRevision
    }
    
    /// 后台进入时间戳，用于判断是否需要重新认证
    @State private var backgroundTime: Date?
    
    /// 剪贴板画廊检测 (对齐 Android MainActivity.onResume 检测 EH 链接)
    @State private var clipboardGallery: GalleryInfo?
    @State private var clipboardInbox = WindowClipboardInbox()
    @State private var showClipboardAlert = false
    @State private var lastClipboardContent: String?

    /// ExHentai 切换提示
    @State private var showExHAlert = false
    @State private var offeredSiteRevision: EhCookieManager.SessionRevision?

    /// Sad Panda / igneous 失效警告 (V-15)
    @State private var showSadPandaAlert = false
    @State private var rejectedSiteRevision: EhCookieManager.SessionRevision?
    /// 磁盘空间不足警告
    @State private var showDiskFullAlert = false

    // MARK: - 同步计算初始页面 (消除白屏)
    init() {
        var gate = StartupGate()
        let step: StartupGate.Step
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.inlineStartupLogin {
            step = .login
        } else {
            step = Self.initialStep(gate)
        }
        #else
        step = Self.initialStep(gate)
        #endif
        if step == .login { gate.beginLogin() }
        _startupGate = State(initialValue: gate)
        _flowStep = State(initialValue: step)
        _accountFollowUp = State(initialValue: step == .main ? Self.synchronizeAccount() : nil)
    }

    private static func initialStep(_ gate: StartupGate) -> StartupGate.Step {
        let settings = AppSettings.shared
        return gate.nextStep(
            showWarning: settings.showWarning,
            lockEnabled: settings.enableSecurity,
            hasSelectedSite: settings.hasSelectedSite
        ) {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.startupSiteFlow { return settings.skipSignIn }
            if !EhOfflineUIFixture.enabled {
                EhCookieManager.shared.ensureCredentialsRestored()
            }
            #else
            EhCookieManager.shared.ensureCredentialsRestored()
            #endif
            let account = AccountProfileStore.shared
            account.synchronize()
            return settings.skipSignIn || account.isSignedIn
        }
    }

    var body: some View {
        // ★ 主界面 + 引导层分离
        //   - flowStep == .main → 直接显示主界面
        //   - 其他 → 显示对应引导/登录页面
        //   不使用 ZStack/opacity，消除不必要的 MainTabView 提前渲染
        let followUp = flowStep == .main ? accountFollowUp : nil
        Group {
            if flowStep == .main {
                MainTabView(clipboardInbox: clipboardInbox)
            } else {
                #if os(iOS)
                // Android's startup scenes (warning, site choice, sign-in) sit under the same
                // `colorPrimaryDark` status bar with light icons as the rest of the app (shots 01-05).
                onboardingOverlay
                    .overlay(alignment: .top) { EhStatusBarStrip() }
                    .ehLightStatusBar()
                #else
                onboardingOverlay
                #endif
            }
        }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        .overlay(alignment: .topTrailing) {
            if EhOfflineUIFixture.startupSiteFlow || EhOfflineUIFixture.reauthenticationFlow {
                Text(AppSettings.shared.gallerySite == .exHentai ? "ExHentai" : "E-Hentai")
                    .font(.caption2)
                    .accessibilityIdentifier("startup-fixture-committed-site")
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if EhOfflineUIFixture.reauthenticationFlow {
                if flowStep == .main {
                    Button("测试站点拒绝") {
                        NotificationCenter.default.post(name: .ehSadPandaDetected,
                                                        object: EhCookieManager.shared.sessionRevision)
                    }
                    .accessibilityIdentifier("fixture-reject-current-site")
                } else if flowStep == .login {
                    Button("测试会话刷新") {
                        EhOfflineUIFixture.switchDrawerMember("970021")
                    }
                    .accessibilityIdentifier("fixture-refresh-retained-account")
                }
            }
        }
        #endif
        // 收藏/下载的轻提示层挂在根上，全 App 共用一个
        .ehToastHost()
        .withGlobalErrorBoundary()
        .task(id: followUp) {
            guard let request = followUp, request == accountFollowUp,
                  flowStep == .main, request != completedAccountFollowUp else { return }
            await postLoginActions(for: request)
            guard !Task.isCancelled, accountFollowUp == request else { return }
            completedAccountFollowUp = request
        }
        .onReceive(NotificationCenter.default.publisher(for: AccountProfileStore.sessionDidChange)) { _ in
            let current = EhCookieManager.shared.sessionRevision
            if offeredSiteRevision != current { showExHAlert = false }
            if rejectedSiteRevision != current { showSadPandaAlert = false }
            // An identity refresh updates the current session, never the admission gate.
            guard flowStep == .main else { return }
            refreshAccountFollowUp()
        }
        .ehWindowOverlay(isPresented: showExHAlert) {
            EhMessageDialog(title: "ExHentai 可用", message: "账号具备 ExHentai 访问权限。是否切换站点？",
                            identifier: "root-exhentai-dialog",
                            buttons: [
                                EhDialogButton("保持 E-Hentai") { showExHAlert = false },
                                EhDialogButton("切换到 ExHentai") {
                                    showExHAlert = false
                                    guard offeredSiteRevision == EhCookieManager.shared.sessionRevision else { return }
                                    GallerySiteSession.selectInApp(.exHentai)
                                },
                            ],
                            onCancel: { showExHAlert = false })
        }
        // Sad Panda / igneous 失效警告 (V-15)
        .onReceive(NotificationCenter.default.publisher(for: .ehSadPandaDetected).receive(on: DispatchQueue.main)) { note in
            guard flowStep == .main, let revision = note.object as? EhCookieManager.SessionRevision,
                  revision == EhCookieManager.shared.sessionRevision else { return }
            rejectedSiteRevision = revision
            showSadPandaAlert = true
        }
        // 磁盘空间不足警告
        .onReceive(NotificationCenter.default.publisher(for: .ehDiskFull)) { _ in
            showDiskFullAlert = true
        }
        .ehWindowOverlay(isPresented: showDiskFullAlert) {
            EhMessageDialog(title: "磁盘空间不足", message: "磁盘空间不足，所有下载已暂停。释放空间后手动恢复下载。",
                            identifier: "root-disk-full-dialog",
                            buttons: [EhDialogButton("我知道了") { showDiskFullAlert = false }],
                            onCancel: { showDiskFullAlert = false })
        }
        .ehWindowOverlay(isPresented: showSadPandaAlert) {
            EhMessageDialog(title: "ExHentai 访问失效",
                            message: "已清除失效的 igneous Cookie。重新登录以恢复 ExHentai 访问，或切换至 E-Hentai。",
                            identifier: "root-sad-panda-dialog",
                            buttons: [
                                EhDialogButton("切换到 E-Hentai") {
                                    showSadPandaAlert = false
                                    guard rejectedSiteRevision == EhCookieManager.shared.sessionRevision else { return }
                                    GallerySiteSession.selectInApp(.eHentai)
                                },
                                EhDialogButton("重新登录", identifier: "root-sad-panda-login") {
                                    showSadPandaAlert = false
                                    guard rejectedSiteRevision == EhCookieManager.shared.sessionRevision else { return }
                                    GallerySiteSession.selectInApp(.eHentai)
                                    startupGate.beginLogin(requiresExplicitLogin: true)
                                    flowStep = .login
                                },
                            ],
                            onCancel: {
                                // A tap outside is the old alert's cancel role: stay signed in on E-Hentai.
                                showSadPandaAlert = false
                                guard rejectedSiteRevision == EhCookieManager.shared.sessionRevision else { return }
                                GallerySiteSession.selectInApp(.eHentai)
                            })
        }
        // Also sets the widget tint, so onboarding (site choice, warning, login) gets it too.
        .ehAppAppearance()
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            // 记录进入后台的时间
            // Fix: 安全认证中不记录 — FaceID/密码对话框会触发 willResignActive
            // 但这不是真正的后台切换，不应触发重新认证
            if flowStep != .security {
                backgroundTime = Date()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // 检查是否需要重新认证
            checkSecurityOnResume()
            // 检查剪贴板中的画廊链接 (对齐 Android MainActivity.onResume)
            checkClipboardForGalleryUrl()
        }
        #elseif os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
            if flowStep != .security {
                backgroundTime = Date()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkSecurityOnResume()
            checkClipboardForGalleryUrl()
        }
        #endif
        .ehWindowOverlay(isPresented: showClipboardAlert) {
            EhMessageDialog(title: "剪切板里有画廊链接",
                            message: clipboardGallery.map { "剪切板含有画廊链接 (GID: \($0.gid))，是否打开？" } ?? "",
                            identifier: "root-clipboard-dialog",
                            buttons: [
                                EhDialogButton("取消") { showClipboardAlert = false },
                                EhDialogButton("查看") {
                                    showClipboardAlert = false
                                    if flowStep == .main, let gallery = clipboardGallery {
                                        clipboardInbox.submit(gallery)
                                    }
                                    clipboardGallery = nil
                                },
                            ],
                            onCancel: { showClipboardAlert = false })
        }
    }
    
    // MARK: - 引导覆盖层

    @ViewBuilder
    private var onboardingOverlay: some View {
        switch flowStep {
        case .warning:
            WarningView(
                onAccept: {
                    AppSettings.shared.showWarning = false
                    determineNextStep()
                },
                onReject: {
                    #if os(macOS)
                    NSApplication.shared.terminate(nil)
                    #else
                    flowStep = .rejected
                    #endif
                }
            )

        case .rejected:
            VStack(spacing: 20) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.secondary)
                Text("未接受内容提示")
                    .font(.title2.bold())
                    .accessibilityIdentifier("startup-warning-rejected")
                Text("请关闭应用。")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)

        case .security:
            SecurityView(onAuthenticated: {
                guard flowStep == .security else { return }
                startupGate.didAuthenticate()
                // Fix: 清除 backgroundTime，防止 FaceID 对话框触发的
                // willResignActive 被 checkSecurityOnResume 误判为"从后台恢复"
                // → 再次设 .security → 无限循环
                backgroundTime = nil
                determineNextStep()
            })

        case .selectSite:
            SelectSiteView(onComplete: {
                determineNextStep()
            })

        case .login:
            if let attempt = startupGate.loginAttempt {
                LoginView(onEntry: { entry in finishLogin(entry, attempt: attempt) })
                    .id(attempt)
            }

        case .main:
            EmptyView()
        }
    }

    // MARK: - 流程控制

    /// 登录后异步操作：获取用户资料 + ExH 检测
    private func postLoginActions(for request: AccountFollowUp) async {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled { return }
        #endif
        let account = AccountProfileStore.shared
        let revision = request.revision
        guard !Task.isCancelled, account.memberID == request.memberID,
              revision == EhCookieManager.shared.sessionRevision else { return }
        await account.refreshName()
        guard !Task.isCancelled, revision == EhCookieManager.shared.sessionRevision else { return }

        // ExH 可达性检测
        do {
            guard let url = URL(string: "https://exhentai.org/") else { return }
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.setValue(EhRequestBuilder.userAgent, forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 10

            let config = URLSessionConfiguration.default
            config.httpCookieStorage = .shared
            let exSession = URLSession(configuration: config)
            let (data, response) = try await exSession.data(for: request)

            if revision == EhCookieManager.shared.sessionRevision, !Task.isCancelled,
               let httpResponse = response as? HTTPURLResponse,
               httpResponse.statusCode == 200, data.count >= 1000 {
                // ExHentai 可访问 — 仅当用户尚未选择 ExHentai 时才提示
                if AppSettings.shared.gallerySite != .exHentai {
                    offeredSiteRevision = revision
                    showExHAlert = true
                }
            }
        } catch {
            debugLog("[RootView] ExHentai 检测失败: \(error)")
        }
    }

    private func determineNextStep() {
        let settings = AppSettings.shared
        let next = startupGate.nextStep(
            showWarning: settings.showWarning,
            lockEnabled: settings.enableSecurity,
            hasSelectedSite: settings.hasSelectedSite
        ) {
            let account = AccountProfileStore.shared
            account.synchronize()
            return account.isSignedIn || settings.skipSignIn
        }
        if next == .login { startupGate.beginLogin() }
        flowStep = next
        if next == .main { refreshAccountFollowUp() }
    }

    private func finishLogin(_ entry: LoginView.Entry, attempt: UUID) {
        guard flowStep == .login, startupGate.loginAttempt == attempt else { return }
        let account = AccountProfileStore.shared
        account.synchronize()
        let canEnter: Bool
        switch entry {
        case .guest:
            canEnter = AppSettings.shared.skipSignIn
        case .signedIn(let revision):
            canEnter = account.isSignedIn && revision == EhCookieManager.shared.sessionRevision
        }
        guard startupGate.acceptLogin(attempt: attempt, canEnterApp: canEnter) else { return }
        flowStep = .main
        refreshAccountFollowUp()
    }

    private func refreshAccountFollowUp() {
        let next = Self.synchronizeAccount()
        if next != accountFollowUp { accountFollowUp = next }
        if next == nil { completedAccountFollowUp = nil }
    }

    private static func synchronizeAccount() -> AccountFollowUp? {
        let account = AccountProfileStore.shared
        account.synchronize()
        GallerySiteSession.reconcileAccount(signedIn: account.isSignedIn)
        guard !AppSettings.shared.skipSignIn, let memberID = account.memberID else { return nil }
        return AccountFollowUp(memberID: memberID, revision: EhCookieManager.shared.sessionRevision)
    }

    private func checkSecurityOnResume() {
        guard AppSettings.shared.enableSecurity else { return }
        guard flowStep == .main || flowStep == .login else { return }
        
        // 检查是否超过安全延迟时间
        if let bgTime = backgroundTime {
            let delaySeconds = AppSettings.shared.securityDelay
            let elapsed = Date().timeIntervalSince(bgTime)
            
            if elapsed > Double(delaySeconds) {
                startupGate.requireAuthentication()
                clipboardGallery = nil
                clipboardInbox.clear()
                showClipboardAlert = false
                flowStep = .security
            }
        }
        
        backgroundTime = nil
    }

    /// 检查剪贴板中的画廊链接 (对齐 Android MainActivity.checkClipboardUrl)
    private func checkClipboardForGalleryUrl() {
        guard flowStep == .main, !GalleryActionService.shared.isOwnGalleryClipboardWrite else { return }

        #if os(iOS)
        // iOS 16+: 先用 detectPatterns 检测是否包含 URL，避免触发粘贴板隐私弹窗
        if #available(iOS 16.0, *) {
            Task {
                do {
                    let patterns: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [\.probableWebURL]
                    let results = try await UIPasteboard.general.detectedPatterns(for: patterns)
                    guard results.contains(\.probableWebURL) else { return }
                    // 剪贴板确实包含 URL，再读取内容 (此时系统不会再弹隐私提示)
                    await MainActor.run {
                        readClipboardContent()
                    }
                } catch {
                    // 检测失败则不读取
                }
            }
        } else {
            readClipboardContent()
        }
        #else
        readClipboardContent()
        #endif
    }

    /// 读取剪贴板内容并匹配画廊链接
    private func readClipboardContent() {
        // The async pasteboard pattern check may finish after the app locks.
        guard flowStep == .main, !GalleryActionService.shared.isOwnGalleryClipboardWrite else { return }
        #if os(iOS)
        guard let content = UIPasteboard.general.string else { return }
        #else
        guard let content = NSPasteboard.general.string(forType: .string) else { return }
        #endif

        // 避免重复检测同一内容
        guard content != lastClipboardContent else { return }
        lastClipboardContent = content

        guard let gallery = ClipboardGalleryLink.parse(in: content) else { return }
        clipboardGallery = gallery
        showClipboardAlert = true
    }
}

#Preview {
    RootView()
}
