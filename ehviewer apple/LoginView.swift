//
//  LoginView.swift
//  ehviewer apple
//
//  登录界面 — E-Hentai Forums 认证
//  对齐 Android: 账号密码登录 / WebView 登录 / Cookie 登录 / 跳过登录
//

import SwiftUI
import EhSettings
import EhAPI
import EhCookie
import EhParser
import WebKit

private enum LoginMethod: String, Identifiable {
    case web, cookie

    var id: String { rawValue }
}

/// 凭据没能写进钥匙串时提醒用户。
///
/// 认证 Cookie 是会话 Cookie，钥匙串写失败 = 这次登录撑不过重启。
/// 不说的话，用户下次打开 App 只会看到自己莫名其妙退登了。
/// 三个登录入口（账号密码 / WebView / 手填 Cookie）共用。
@MainActor
private func warnIfCredentialsNotPersisted() {
    guard EhCookieManager.credentialPersistenceFailed else { return }
    EhCookieManager.credentialPersistenceFailed = false
    EhToast.failure("凭据未能保存，重启后可能需要重新登录")
}

struct LoginView: View {
    @Environment(\.dismiss) private var dismiss
    var allowsDismiss = false
    var onEntry: (Entry) -> Void = { _ in }

    enum Entry {
        case guest
        case signedIn(EhCookieManager.SessionRevision)
    }

    private enum Field: Hashable { case username, password }

    @State private var method: LoginMethod?
    @State private var username = ""
    @State private var password = ""
    @State private var showsPassword = false
    @State private var isLoading = false
    @State private var passwordAttempt: EhCookieManager.ImportAttempt?
    @State private var passwordTask: Task<Void, Never>?
    @State private var invalidField: Field?
    @State private var errorMessage: String?
    @State private var blockedByChallenge = false
    @FocusState private var usernameFocused: Bool
    @FocusState private var passwordFocused: Bool
    @Environment(\.ehWindowMetrics) private var windowMetrics
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    @State private var fixtureSubmissionCount = 0
    #endif

    var body: some View {
        NavigationStack {
            form
                .overlay {
                    if isLoading {
                        ZStack {
                            Color.black.opacity(0.16).ignoresSafeArea()
                            ProgressView("正在登录")
                                .padding(16)
                                .background(EhColor.windowBackground, in: RoundedRectangle(cornerRadius: 4))
                                .accessibilityIdentifier("account-login-progress")
                        }
                    }
                }
                #if os(iOS)
                // SignInScene is a full-screen scene with no Toolbar (shot 04). Opened over the
                // app (drawer, settings), Android leaves it with Back: iOS has no Back key, so
                // a back arrow floats where the Toolbar's would be, as on gallery detail, and
                // the leading-edge swipe does the same.
                .toolbar(.hidden, for: .navigationBar)
                .overlay(alignment: .topLeading) {
                    if allowsDismiss { closeButton }
                }
                .background {
                    if allowsDismiss {
                        LeadingEdgeBackBridge(enabled: method == nil && !isLoading, onFinish: { commit, _ in
                            if commit && !isLoading { dismiss() }
                        })
                        .allowsHitTesting(false)
                    }
                }
                .navigationDestination(item: $method) { method in
                    alternate(method, pushed: true)
                }
                #else
                .navigationTitle("登录")
                .sheet(item: $method) { method in
                    alternate(method, pushed: false)
                }
                .toolbar {
                    if allowsDismiss {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { dismiss() }
                                .accessibilityIdentifier("account-login-close")
                                .disabled(isLoading)
                        }
                    }
                }
                #endif
        }
        .interactiveDismissDisabled(isLoading)
        .onDisappear {
            passwordAttempt?.cancel()
            passwordAttempt = nil
            passwordTask?.cancel()
            passwordTask = nil
            isLoading = false
        }
    }

    /// scene_login.xml: a `fillViewport` ScrollView padded `keyline_margin`; the launcher icon
    /// (padded `keyline_margin`), the username and password TextInputLayouts at least
    /// `single_max_width` wide, a weighted Space, the 注册 / 登录 button bar, then the three
    /// underlined `textColorThemeAccent` links.
    private var form: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(spacing: 0) {
                    Image("AppLogo")
                        .resizable()
                        .frame(width: 72, height: 72)
                        .clipShape(Circle())
                        .padding(windowMetrics.keylineMargin)
                        .accessibilityHidden(true)

                    VStack(spacing: 0) {
                        EhDialogTextField(hint: "用户名", text: $username,
                                          error: invalidField == .username ? "用户名不可为空" : nil,
                                          identifier: "account-login-username",
                                          errorIdentifier: "account-login-username-required",
                                          focused: $usernameFocused,
                                          onSubmit: { passwordFocused = true })
                            .textContentType(.username)
                            .submitLabel(.next)
                            .submitScope()
                        EhDialogTextField(hint: "密码", text: $password,
                                          error: invalidField == .password ? "密码不可为空" : nil,
                                          identifier: "account-login-password",
                                          errorIdentifier: "account-login-password-required",
                                          focused: $passwordFocused,
                                          passwordVisible: $showsPassword,
                                          toggleIdentifier: "account-login-password-visibility",
                                          onSubmit: submitPassword)
                            .textContentType(.password)
                            .submitLabel(.done)
                            .submitScope()
                    }
                    // `minWidth = single_max_width`, `wrap_content`: the fields keep that width.
                    .frame(width: windowMetrics.singleMaxWidth)
                    .onChange(of: username) { if invalidField == .username { invalidField = nil } }
                    .onChange(of: password) { if invalidField == .password { invalidField = nil } }

                    Spacer(minLength: 16)

                    if let errorMessage {
                        VStack(spacing: 6) {
                            Text(errorMessage)
                                .font(EhFont.caption)
                                .foregroundStyle(EhColor.danger)
                                .accessibilityIdentifier("account-login-error")
                                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                                .accessibilityValue(EhOfflineUIFixture.inlineLoginFlow ? String(fixtureSubmissionCount) : "")
                                #endif
                            if blockedByChallenge {
                                Button("改用网页登录") { open(.web) }
                                    .foregroundStyle(EhColor.textThemePrimary)
                                    .accessibilityIdentifier("account-login-web-fallback")
                            }
                        }
                        .padding(.bottom, 8)
                    }

                    // buttonPanel: two weighted borderless buttons, 注册 in colorAccent and
                    // 登录 in colorPrimary, both bold.
                    HStack(spacing: 0) {
                        Link(destination: URL(string: EhURL.registerUrl)!) { buttonBarLabel("注册") }
                            .foregroundStyle(EhColor.accent)
                        Button(action: submitPassword) { buttonBarLabel("登录") }
                            .foregroundStyle(EhColor.primary)
                            .accessibilityIdentifier("account-login-submit")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)

                    routeLink("通过网页登录", identifier: "account-login-method-web") { open(.web) }
                        .padding(.bottom, 8)
                    routeLink("通过 Cookie 登录", identifier: "account-login-method-cookie") { open(.cookie) }
                        .padding(.bottom, 8)
                    routeLink("游客模式", identifier: "account-login-guest", action: enterGuestMode)
                }
                .buttonStyle(.plain)
                .padding(windowMetrics.keylineMargin)
                .frame(maxWidth: .infinity, minHeight: viewport.size.height)
                .disabled(isLoading)
            }
            .accessibilityIdentifier("account-login-scroll")
            .scrollDismissesKeyboard(.interactively)
        }
        .background(EhColor.windowBackground.ignoresSafeArea())
    }

    /// `buttonBarButtonStyle`: a borderless 48-high button with 14sp bold text.
    private func buttonBarLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 14, weight: .bold))
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
    }

    private func routeLink(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14))
                .underline()
                .foregroundStyle(EhColor.textThemeAccent)
        }
        .accessibilityIdentifier(identifier)
    }

    #if os(iOS)
    /// Back for a sign-in opened over the app: Android's Toolbar navigation icon, without the bar.
    private var closeButton: some View {
        Button { dismiss() } label: {
            EhDrawableIcon("v_arrow_left_dark_x24")
                .foregroundStyle(EhColor.drawablePrimary)
                .frame(width: EhWindowMetrics.toolbarNavigationWidth, height: windowMetrics.toolbarHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityLabel("返回")
        .accessibilityIdentifier("account-login-close")
    }
    #endif

    private func open(_ method: LoginMethod) {
        guard !isLoading else { return }
        usernameFocused = false
        passwordFocused = false
        showsPassword = false
        self.method = method
    }

    @ViewBuilder
    private func alternate(_ method: LoginMethod, pushed: Bool) -> some View {
        switch method {
        case .web:
            WebViewLoginView(isPushed: pushed, onEntry: onEntry)
        case .cookie:
            CookieLoginView(isPushed: pushed, onEntry: onEntry)
        }
    }

    private func enterGuestMode() {
        guard !isLoading else { return }
        usernameFocused = false
        passwordFocused = false
        GallerySiteSession.enterGuestMode()
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if !EhOfflineUIFixture.inlineLoginFlow { EhCookieManager.shared.injectNWCookie() }
        #else
        EhCookieManager.shared.injectNWCookie()
        #endif
        onEntry(.guest)
        if allowsDismiss { dismiss() }
    }

    private func submitPassword() {
        guard !isLoading else { return }
        errorMessage = nil
        blockedByChallenge = false
        guard !username.isEmpty else {
            invalidField = .username
            usernameFocused = true
            return
        }
        guard !password.isEmpty else {
            invalidField = .password
            passwordFocused = true
            return
        }
        invalidField = nil
        usernameFocused = false
        passwordFocused = false
        showsPassword = false
        isLoading = true
        let name = username, secret = password
        let attempt = EhCookieManager.ImportAttempt()
        passwordAttempt = attempt
        passwordTask = Task { await signIn(username: name, password: secret, attempt: attempt) }
    }

    private func signIn(username: String, password: String, attempt: EhCookieManager.ImportAttempt) async {
        defer {
            if passwordAttempt === attempt {
                passwordAttempt = nil
                passwordTask = nil
                isLoading = false
            }
        }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.inlineLoginFlow {
            fixtureSubmissionCount += 1
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, passwordAttempt === attempt else { return }
            blockedByChallenge = true
            errorMessage = "需要浏览器验证。"
            return
        }
        #endif
        do {
            let login = try await EhAPI.shared.signIn(username: username, password: password)
            guard passwordAttempt === attempt, !Task.isCancelled else { return }
            guard let member = login.credentials.memberId, let hash = login.credentials.passHash else {
                throw EhError.loginSessionUnavailable
            }
            let manager = EhCookieManager.shared
            guard let revision = await manager.applyImportedLogin(
                memberId: member, passHash: hash, igneous: login.credentials.igneous, attempt: attempt
            ), revision == manager.sessionRevision else { return }

            let profile = AccountProfileStore.shared
            profile.rememberLoginName(login.name, for: member)
            profile.broadcastSessionChange()
            warnIfCredentialsNotPersisted()
            guard passwordAttempt === attempt, revision == manager.sessionRevision else { return }
            self.password = ""
            onEntry(.signedIn(revision))
            if allowsDismiss { dismiss() }
        } catch let error as EhParseError {
            guard passwordAttempt === attempt else { return }
            switch error {
            case .signInError(let msg): errorMessage = msg
            case .parseFailure(let msg): errorMessage = "解析失败：\(msg)"
            }
        } catch let error as EhError {
            guard passwordAttempt === attempt else { return }
            if case .cloudflare403 = error {
                blockedByChallenge = true
                errorMessage = "需要浏览器验证。"
            } else if case .loginSessionUnavailable = error {
                errorMessage = error.localizedDescription
            } else {
                errorMessage = "网络错误：\(error.localizedDescription)"
            }
        } catch {
            guard passwordAttempt === attempt, !(error is CancellationError) else { return }
            errorMessage = "网络错误：\(error.localizedDescription)"
        }
    }
}

// MARK: - WebView 登录 (对齐 Android WebView 登录方式)

struct WebViewLoginView: View {
    @Environment(\.dismiss) private var dismiss
    var isPushed = false
    var onEntry: (LoginView.Entry) -> Void = { _ in }

    @State private var isLoading = true
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    @State private var fixtureProfileEvents = 0
    #endif

    var body: some View {
        if isPushed { page.ehToolbarActivity() }
        else { NavigationStack { page } }
    }

    private var page: some View {
        Group {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.delayedWebLoginFlow {
                VStack {
                    HStack {
                        Button("暂存测试结果") { EhOfflineUIFixture.captureWebLoginSnapshot() }
                            .accessibilityIdentifier("fixture-web-login-hold")
                        Button("交付最早结果") { EhOfflineUIFixture.releaseWebLoginSnapshot() }
                            .accessibilityIdentifier("fixture-web-login-release")
                    }
                    Text("\(AccountProfileStore.shared.memberID ?? "none") / \(fixtureProfileEvents)")
                        .accessibilityIdentifier("fixture-web-login-account-events")
                    browser
                }
                .onReceive(NotificationCenter.default.publisher(for: AccountProfileStore.sessionDidChange)) { _ in
                    fixtureProfileEvents += 1
                }
            } else if EhOfflineUIFixture.inlineLoginFlow {
                Text("网页验证测试页").accessibilityIdentifier("account-login-local-web")
            } else {
                browser
            }
            #else
            browser
            #endif
        }
        // WebViewSignInScene is a bare WebView that Android leaves with Back; pushed from the
        // sign-in scene on iOS it gets the Toolbar's back arrow (`ehToolbarActivity`).
        .ehPushedPageHeader("网页登录")
        #if os(macOS)
        .toolbar {
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        #endif
    }

    private var browser: some View {
        ZStack {
            WebViewLogin(isLoading: $isLoading) { revision in
                onEntry(.signedIn(revision))
                dismiss()
            }
            if isLoading { ProgressView("加载中…") }
        }
    }
}

/// One WebKit login lifetime on both platforms. Representables only mount and detach.
struct WebViewLogin {
    @Binding var isLoading: Bool
    var onLoginDetected: (EhCookieManager.SessionRevision) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeWebView(coordinator: Coordinator) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        coordinator.attach(view)
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.delayedWebLoginFlow { return view }
        #endif
        if let url = URL(string: EhURL.signInReferer) {
            view.load(URLRequest(url: url))
        }
        return view
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        private var presentation: WebViewLogin?
        private weak var webView: WKWebView?
        private let attempt = EhCookieManager.ImportAttempt()
        private var scheduledRead: Task<Void, Never>?
        private var cookieReadPending = false
        private var readAgain = false
        private var submitting = false

        init(_ presentation: WebViewLogin) { self.presentation = presentation }

        func attach(_ view: WKWebView) {
            webView = view
            view.navigationDelegate = self
            view.configuration.websiteDataStore.httpCookieStore.add(self)
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.delayedWebLoginFlow {
                EhOfflineUIFixture.requestWebLoginSnapshot = { [weak self] in self?.readCookies() }
            }
            #endif
        }

        func detach(_ view: WKWebView) {
            attempt.cancel()
            scheduledRead?.cancel()
            scheduledRead = nil
            presentation = nil
            webView = nil
            view.navigationDelegate = nil
            view.configuration.websiteDataStore.httpCookieStore.remove(self)
            view.stopLoading()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            presentation?.isLoading = false
            readCookies()
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            presentation?.isLoading = true
        }

        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            guard presentation != nil, !submitting, scheduledRead == nil else { return }
            // Give the WebKit store time to settle; navigation completion can read immediately.
            scheduledRead = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(500)) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                scheduledRead = nil
                readCookies()
            }
        }

        private func readCookies() {
            guard let view = webView, presentation != nil, !submitting else { return }
            guard !cookieReadPending else {
                readAgain = true
                return
            }
            cookieReadPending = true
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.delayedWebLoginFlow {
                // Hold this exact receiver even across teardown, as WebKit can with an outstanding callback.
                EhOfflineUIFixture.holdWebLoginSnapshot(receiveCookies)
                return
            }
            #endif
            view.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                self?.receiveCookies(cookies)
            }
        }

        private func receiveCookies(_ cookies: [HTTPCookie]) {
            cookieReadPending = false
            guard presentation != nil, !submitting else { return }
            guard let pair = EhCookieManager.forumLoginPair(in: cookies),
                  let member = pair.memberId, let hash = pair.passHash else {
                if readAgain {
                    readAgain = false
                    readCookies()
                }
                return
            }

            submitting = true
            Task { @MainActor in
                let manager = EhCookieManager.shared
                let revision: EhCookieManager.SessionRevision?
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if EhOfflineUIFixture.delayedWebLoginFlow {
                    // No simulator Cookie or Keychain writes. Queue acceptance itself is package-tested.
                    EhOfflineUIFixture.drawerMember = member
                    revision = manager.sessionRevision
                } else {
                    revision = await manager.applyImportedLogin(
                        memberId: member, passHash: hash, igneous: nil, attempt: attempt
                    )
                }
                #else
                revision = await manager.applyImportedLogin(
                    memberId: member, passHash: hash, igneous: nil, attempt: attempt
                )
                #endif
                guard let revision, revision == manager.sessionRevision else { return }
                // Publish any still-current committed identity, even after teardown.
                AccountProfileStore.shared.beginImportedSession()
                warnIfCredentialsNotPersisted()
                guard revision == manager.sessionRevision else { return }
                presentation?.onLoginDetected(revision)
            }
        }
    }
}

#if os(iOS)
extension WebViewLogin: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.detach(view)
    }
}
#else
extension WebViewLogin: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { makeWebView(coordinator: context.coordinator) }
    func updateNSView(_ nsView: WKWebView, context: Context) {}

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.detach(view)
    }
}
#endif

// MARK: - Cookie 登录

struct CookieLoginView: View {
    @Environment(\.dismiss) private var dismiss
    var isPushed = false
    var onEntry: (LoginView.Entry) -> Void = { _ in }

    @State private var member = ""
    @State private var passHash = ""
    @State private var igneous = ""
    @State private var draft = ""
    @State private var showsEditor = false
    @State private var status: ImportStatus?
    @State private var isApplying = false
    @State private var showsFormatWarning = false

    private enum ImportStatus: Equatable {
        case fulfilled, incomplete
    }

    private var input: EhCookieTextParser.Result {
        func cleaned(_ value: String) -> String? {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let optional = cleaned(igneous)
        return .init(memberId: cleaned(member), passHash: cleaned(passHash),
                     igneous: optional?.lowercased() == "mystery" ? nil : optional)
    }

    var body: some View {
        if isPushed {
            page.ehToolbarActivity()
        } else {
            NavigationStack { page }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 40))
                    .foregroundStyle(EhColor.primary)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                Text("填写论坛 Cookie，或从剪切板导入。igneous 为可选字段。")
                    .font(EhFont.caption)
                    .foregroundStyle(EhColor.textSecondary)
                VStack(alignment: .leading, spacing: 12) {
                    fieldLabel("ipb_member_id")
                    TextField("ipb_member_id", text: $member)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("cookie-login-member")
                        #if os(iOS)
                        .keyboardType(.asciiCapableNumberPad)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    fieldLabel("ipb_pass_hash")
                    SecureField("ipb_pass_hash", text: $passHash)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("cookie-login-hash")
                        .autocorrectionDisabled()
                    fieldLabel("igneous")
                    SecureField("igneous", text: $igneous)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("cookie-login-igneous")
                        .autocorrectionDisabled()
                }

                if let status {
                    Text(status == .fulfilled ? "Cookie 已填入，尚未保存。" : "未识别到完整的会员 ID 和密码哈希。原有输入未更改。")
                        .font(EhFont.caption)
                        .foregroundStyle(status == .fulfilled ? EhColor.textSecondary : EhColor.danger)
                        .accessibilityIdentifier("cookie-login-import-status")
                }

                Button {
                    showsEditor.toggle()
                } label: {
                    Label("输入 Cookie 文本", systemImage: showsEditor ? "chevron.down" : "chevron.right")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(EhColor.textThemePrimary)
                .accessibilityIdentifier("cookie-login-show-text")
                .accessibilityValue(showsEditor ? "已展开" : "已折叠")

                if showsEditor {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("支持浏览器导出 JSON、Cookie 请求头和键值对。")
                            .font(EhFont.caption)
                            .foregroundStyle(EhColor.textSecondary)
                        TextEditor(text: $draft)
                            .frame(minHeight: 88)
                            .font(.system(.footnote, design: .monospaced))
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(EhColor.divider).allowsHitTesting(false) }
                            .accessibilityIdentifier("cookie-login-text")
                        Button("识别并填入") { fillFields(from: draft) }
                            .accessibilityIdentifier("cookie-login-detect")
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.top, 8)
                }
                Text("凭据保存在本机钥匙串，不随备份迁移。")
                    .font(EhFont.caption)
                    .foregroundStyle(EhColor.textSecondary)
            }
            .frame(maxWidth: 420, alignment: .leading)
            .padding(20)
            .frame(maxWidth: .infinity)
            .disabled(isApplying)
        }
        .accessibilityIdentifier("cookie-login-scroll")
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actionBar
        }
        // CookieSignInScene has no Toolbar and leaves with Back; pushed from the sign-in scene
        // on iOS it gets the Toolbar's back arrow (`ehToolbarActivity`).
        .ehPushedPageHeader("Cookie 登录")
        #if os(macOS)
        .toolbar {
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        #endif
        .ehWindowOverlay(isPresented: showsFormatWarning) {
            EhMessageDialog(title: "警告", message: "看起来您输入的 Cookie 是错误的，最好检查一下。",
                            identifier: "cookie-format-warning-dialog",
                            buttons: [
                                EhDialogButton("取消") { showsFormatWarning = false },
                                EhDialogButton("继续登录") {
                                    showsFormatWarning = false
                                    Task { await applyCookies() }
                                },
                            ],
                            onCancel: { showsFormatWarning = false })
        }
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(.footnote, design: .monospaced))
            .foregroundStyle(EhColor.textSecondary)
            .accessibilityHidden(true)
    }

    private var actionBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                #if os(iOS)
                PasteButton(payloadType: String.self) { items in
                    guard let text = items.first else { return }
                    Task { @MainActor in fillFields(from: text) }
                }
                .labelStyle(.titleAndIcon)
                .accessibilityIdentifier("cookie-login-paste")
                #else
                Button("从剪切板导入") {
                    guard let text = NSPasteboard.general.string(forType: .string) else { return }
                    fillFields(from: text)
                }
                #endif
                Spacer(minLength: 0)
                Button("登录") { confirmImport() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("cookie-login-confirm")
                    .disabled(!input.isUsable)
            }
            .disabled(isApplying)
            .frame(maxWidth: 420)
            .padding(.horizontal, 20)
            .padding(.vertical, 7)
        }
        .frame(maxWidth: .infinity)
        .background(EhColor.windowBackground)
    }

    private func fillFields(from text: String) {
        let parsed = EhCookieTextParser.parse(text)
        guard let id = parsed.memberId, let hash = parsed.passHash else {
            status = .incomplete
            return
        }
        member = id
        passHash = hash
        igneous = parsed.igneous ?? ""
        draft = ""
        showsEditor = false
        status = .fulfilled
    }

    private func confirmImport() {
        guard let id = input.memberId, let hash = input.passHash else { return }
        let numeric = id.utf8.allSatisfy { (48...57).contains($0) }
        let validHash = hash.utf8.count == 32 && hash.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) }
        if numeric && validHash { Task { await applyCookies() } }
        else { showsFormatWarning = true }
    }

    private func applyCookies() async {
        let cookies = input
        guard !isApplying, let memberId = cookies.memberId, let passHash = cookies.passHash else { return }
        isApplying = true
        defer { isApplying = false }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.cookieLoginFlow {
            // The simulator fixture never writes session cookies or contacts a site.
            guard memberId == "970021", passHash == String(repeating: "a", count: 32),
                  cookies.igneous == "neutral-fixture" else { return }
            EhOfflineUIFixture.switchDrawerMember("970021")
            onEntry(.signedIn(EhCookieManager.shared.sessionRevision))
            dismiss()
            return
        }
        #endif
        let manager = EhCookieManager.shared
        guard let revision = await manager.applyImportedLogin(
            memberId: memberId, passHash: passHash, igneous: cookies.igneous
        ), revision == manager.sessionRevision else { return }
        AccountProfileStore.shared.beginImportedSession()
        warnIfCredentialsNotPersisted()
        onEntry(.signedIn(revision))
        dismiss()
    }
}

#Preview {
    LoginView()
}
