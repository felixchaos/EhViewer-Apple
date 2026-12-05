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
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    var allowsDismiss = false

    private enum Field: Hashable { case username, password }

    @State private var method: LoginMethod?
    @State private var username = ""
    @State private var password = ""
    @State private var showsPassword = false
    @State private var isLoading = false
    @State private var invalidField: Field?
    @State private var errorMessage: String?
    @State private var blockedByChallenge = false
    @FocusState private var focus: Field?
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    @State private var fixtureSubmissionCount = 0
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image("AppLogo")
                        .resizable()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .padding(.bottom, 6)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 10) {
                        TextField("用户名", text: $username)
                            .textContentType(.username)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                            .textFieldStyle(.roundedBorder)
                            .submitLabel(.next)
                            .focused($focus, equals: .username)
                            .accessibilityIdentifier("account-login-username")
                            .onSubmit { focus = .password }
                            .submitScope()
                        if invalidField == .username {
                            Text("请输入用户名").font(EhFont.caption).foregroundStyle(EhColor.danger)
                                .accessibilityIdentifier("account-login-username-required")
                        }

                        HStack(spacing: 8) {
                            Group {
                                if showsPassword { TextField("密码", text: $password) }
                                else { SecureField("密码", text: $password) }
                            }
                            .textFieldStyle(.roundedBorder)
                            .textContentType(.password)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($focus, equals: .password)
                            .accessibilityIdentifier("account-login-password")
                            .onSubmit(submitPassword)
                            .submitScope()
                            Button {
                                showsPassword.toggle()
                            } label: {
                                Label(showsPassword ? "隐藏密码" : "显示密码",
                                      systemImage: showsPassword ? "eye.slash" : "eye")
                                    .labelStyle(.iconOnly)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("account-login-password-visibility")
                        }
                        if invalidField == .password {
                            Text("请输入密码").font(EhFont.caption).foregroundStyle(EhColor.danger)
                                .accessibilityIdentifier("account-login-password-required")
                        }
                    }
                    .onChange(of: username) { if invalidField == .username { invalidField = nil } }
                    .onChange(of: password) { if invalidField == .password { invalidField = nil } }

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
                                    .accessibilityIdentifier("account-login-web-fallback")
                            }
                        }
                    }

                    HStack(spacing: 14) {
                        Link("注册", destination: URL(string: EhURL.registerUrl)!)
                            .buttonStyle(.bordered)
                            .frame(maxWidth: .infinity)
                        Button("登录", action: submitPassword)
                            .buttonStyle(.borderedProminent)
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("account-login-submit")
                    }

                    routeButton("网页登录", method: .web)
                    routeButton("Cookie 登录", method: .cookie)
                    Button("以访客身份浏览", action: enterGuestMode)
                        .accessibilityIdentifier("account-login-guest")
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
                .padding(20)
                .disabled(isLoading)
            }
            .accessibilityIdentifier("account-login-scroll")
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if isLoading {
                    ZStack {
                        Color.black.opacity(0.16).ignoresSafeArea()
                        ProgressView("正在登录")
                            .padding(16)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityIdentifier("account-login-progress")
                    }
                }
            }
            .navigationTitle("登录")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $method) { method in
                alternate(method, pushed: true)
            }
            #else
            .sheet(item: $method) { method in
                alternate(method, pushed: false)
            }
            #endif
            .toolbar {
                if allowsDismiss {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { dismiss() }
                            .accessibilityIdentifier("account-login-close")
                            .disabled(isLoading)
                    }
                }
            }
        }
        .interactiveDismissDisabled(isLoading)
    }

    private func routeButton(_ label: String, method: LoginMethod) -> some View {
        Button(label) { open(method) }
            .foregroundStyle(EhColor.accent)
            .accessibilityIdentifier("account-login-method-\(method.rawValue)")
    }

    private func open(_ method: LoginMethod) {
        guard !isLoading else { return }
        focus = nil
        showsPassword = false
        self.method = method
    }

    @ViewBuilder
    private func alternate(_ method: LoginMethod, pushed: Bool) -> some View {
        switch method {
        case .web:
            WebViewLoginView(isPushed: pushed).environment(appState)
        case .cookie:
            CookieLoginView(isPushed: pushed).environment(appState)
        }
    }

    private func enterGuestMode() {
        guard !isLoading else { return }
        focus = nil
        AppSettings.shared.gallerySite = .eHentai
        AppSettings.shared.skipSignIn = true
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if !EhOfflineUIFixture.inlineLoginFlow { EhCookieManager.shared.injectNWCookie() }
        #else
        EhCookieManager.shared.injectNWCookie()
        #endif
        appState.checkLoginStatus()
        NotificationCenter.default.post(name: .ehGuestModeEntered, object: nil)
        if allowsDismiss { dismiss() }
    }

    private func submitPassword() {
        guard !isLoading else { return }
        errorMessage = nil
        blockedByChallenge = false
        guard !username.isEmpty else {
            invalidField = .username
            focus = .username
            return
        }
        guard !password.isEmpty else {
            invalidField = .password
            focus = .password
            return
        }
        invalidField = nil
        focus = nil
        showsPassword = false
        isLoading = true
        let name = username, secret = password
        Task { await signIn(username: name, password: secret) }
    }

    private func signIn(username: String, password: String) async {
        defer { isLoading = false }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.inlineLoginFlow {
            fixtureSubmissionCount += 1
            try? await Task.sleep(for: .seconds(3))
            blockedByChallenge = true
            errorMessage = "需要浏览器验证。"
            return
        }
        #endif
        do {
            _ = try await EhAPI.shared.signIn(username: username, password: password)
            let cookies = EhCookieManager.shared
            cookies.syncLoginCookies()
            cookies.injectNWCookie()
            let profile = AccountProfileStore.shared
            profile.synchronize()
            guard let memberID = profile.memberID else {
                errorMessage = "登录会话不可用。"
                return
            }
            profile.rememberLoginName(username, for: memberID)
            profile.broadcastSessionChange()
            AppSettings.shared.isLogin = true
            warnIfCredentialsNotPersisted()
            self.password = ""
            appState.checkLoginStatus()
            if allowsDismiss { dismiss() }
        } catch let error as EhParseError {
            switch error {
            case .signInError(let msg): errorMessage = msg
            case .parseFailure(let msg): errorMessage = "解析失败：\(msg)"
            }
        } catch let error as EhError {
            if case .cloudflare403 = error {
                blockedByChallenge = true
                errorMessage = "需要浏览器验证。"
            } else {
                errorMessage = "网络错误：\(error.localizedDescription)"
            }
        } catch {
            errorMessage = "网络错误：\(error.localizedDescription)"
        }
    }
}

// MARK: - WebView 登录 (对齐 Android WebView 登录方式)

struct WebViewLoginView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    var isPushed = false

    @State private var isLoading = true
    @State private var loginDetected = false

    var body: some View {
        if isPushed { page }
        else { NavigationStack { page } }
    }

    private var page: some View {
        Group {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if EhOfflineUIFixture.inlineLoginFlow {
                Text("网页验证测试页").accessibilityIdentifier("account-login-local-web")
            } else {
                browser
            }
            #else
            browser
            #endif
        }
        .navigationTitle("网页登录")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private var browser: some View {
        ZStack {
            WebViewLogin(
                isLoading: $isLoading,
                onLoginDetected: {
                    guard !loginDetected else { return }
                    loginDetected = true
                    AccountProfileStore.shared.beginImportedSession()
                    warnIfCredentialsNotPersisted()
                    AppSettings.shared.isLogin = true
                    appState.checkLoginStatus()
                    dismiss()
                }
            )
            if isLoading { ProgressView("加载中…") }
        }
    }
}

#if os(iOS)
struct WebViewLogin: UIViewRepresentable {
    @Binding var isLoading: Bool
    var onLoginDetected: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // An explicit login uses a fresh web session; an old WebKit cookie pair
        // must not silently restore an account after app sign-out.
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        // 使用 iOS Safari 原生 UA — Cloudflare Turnstile 需要真实浏览器 UA

        // 监听 Cookie 变化 — 登录成功后 Cookie 被设置时立即检测
        config.websiteDataStore.httpCookieStore.add(context.coordinator)

        // 加载论坛登录页面
        if let url = URL(string: EhURL.signInReferer) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        let parent: WebViewLogin
        private var hasDetected = false
        private weak var webView: WKWebView?

        init(_ parent: WebViewLogin) { self.parent = parent }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            self.webView = webView
            parent.isLoading = false
            checkForLoginCookies(webView: webView)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            self.webView = webView
            parent.isLoading = true
        }

        // WKHTTPCookieStoreObserver — Cookie 变化时自动触发
        // WKWebView 的 cookie store 在 cookiesDidChange 通知时可能尚未完全提交，
        // 直接调用 getAllCookies 可能获取不到最新值，添加延迟确保 cookie 已写入
        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            guard !hasDetected, let webView = self.webView else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.hasDetected else { return }
                self.checkForLoginCookies(webView: webView)
            }
        }

        private func checkForLoginCookies(webView: WKWebView) {
            guard !hasDetected else { return }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                let forumCookies = cookies.filter {
                    let domain = $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    return domain == "forums.e-hentai.org" || domain == "e-hentai.org"
                }
                guard let member = forumCookies.first(where: { $0.name == EhCookieManager.keyIPBMemberId })?.value,
                      let hash = forumCookies.first(where: { $0.name == EhCookieManager.keyIPBPassHash })?.value,
                      !member.isEmpty, !hash.isEmpty
                else { return }
                Task { @MainActor in
                    guard !self.hasDetected else { return }
                    self.hasDetected = true
                    await EhCookieManager.shared.applyImportedLogin(memberId: member, passHash: hash, igneous: nil)
                    self.parent.onLoginDetected()
                }
            }
        }
    }
}
#else
// macOS 使用 NSViewRepresentable
struct WebViewLogin: NSViewRepresentable {
    @Binding var isLoading: Bool
    var onLoginDetected: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        // An explicit login uses a fresh web session; an old WebKit cookie pair
        // must not silently restore an account after app sign-out.
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        // 使用 macOS Safari 原生 UA — Cloudflare Turnstile 需要真实浏览器 UA

        // 监听 Cookie 变化
        config.websiteDataStore.httpCookieStore.add(context.coordinator)

        if let url = URL(string: EhURL.signInReferer) {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        let parent: WebViewLogin
        private var hasDetected = false
        private weak var webView: WKWebView?

        init(_ parent: WebViewLogin) { self.parent = parent }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            self.webView = webView
            parent.isLoading = false
            checkForLoginCookies(webView: webView)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            self.webView = webView
            parent.isLoading = true
        }

        // WKHTTPCookieStoreObserver — Cookie 变化时自动触发
        // WKWebView 的 cookie store 在 cookiesDidChange 通知时可能尚未完全提交，
        // 添加延迟确保 cookie 已写入
        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
            guard !hasDetected, let webView = self.webView else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.hasDetected else { return }
                self.checkForLoginCookies(webView: webView)
            }
        }

        private func checkForLoginCookies(webView: WKWebView) {
            guard !hasDetected else { return }

            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                let forumCookies = cookies.filter {
                    let domain = $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                    return domain == "forums.e-hentai.org" || domain == "e-hentai.org"
                }
                guard let member = forumCookies.first(where: { $0.name == EhCookieManager.keyIPBMemberId })?.value,
                      let hash = forumCookies.first(where: { $0.name == EhCookieManager.keyIPBPassHash })?.value,
                      !member.isEmpty, !hash.isEmpty
                else { return }
                Task { @MainActor in
                    guard !self.hasDetected else { return }
                    self.hasDetected = true
                    await EhCookieManager.shared.applyImportedLogin(memberId: member, passHash: hash, igneous: nil)
                    self.parent.onLoginDetected()
                }
            }
        }
    }
}
#endif

// MARK: - Cookie 登录

struct CookieLoginView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    var isPushed = false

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
            page
        } else {
            NavigationStack { page }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 40))
                    .foregroundStyle(EhColor.accent)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                Text("填写论坛 Cookie，或从剪贴板导入。igneous 为可选字段。")
                    .font(EhFont.caption)
                    .foregroundStyle(EhColor.secondaryLabel)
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
                        .foregroundStyle(status == .fulfilled ? EhColor.secondaryLabel : EhColor.danger)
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
                .foregroundStyle(EhColor.accent)
                .accessibilityIdentifier("cookie-login-show-text")
                .accessibilityValue(showsEditor ? "已展开" : "已折叠")

                if showsEditor {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("支持浏览器导出 JSON、Cookie 请求头和键值对。")
                            .font(EhFont.caption)
                            .foregroundStyle(EhColor.secondaryLabel)
                        TextEditor(text: $draft)
                            .frame(minHeight: 88)
                            .font(.system(.footnote, design: .monospaced))
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(EhColor.cardStroke).allowsHitTesting(false) }
                            .accessibilityIdentifier("cookie-login-text")
                        Button("识别并填入") { fillFields(from: draft) }
                            .accessibilityIdentifier("cookie-login-detect")
                            .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.top, 8)
                }
                Text("凭据保存在本机钥匙串，不随备份迁移。")
                    .font(EhFont.caption)
                    .foregroundStyle(EhColor.secondaryLabel)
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
        .navigationTitle("Cookie 登录")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if !isPushed {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .alert("Cookie 格式异常", isPresented: $showsFormatWarning) {
            Button("继续登录") { Task { await applyCookies() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会员 ID 应为数字，密码哈希通常为 32 位小写字母或数字。")
        }
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(.footnote, design: .monospaced))
            .foregroundStyle(EhColor.secondaryLabel)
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
                Button("从剪贴板导入") {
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
        .background(EhColor.background)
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
            dismiss()
            return
        }
        #endif
        await EhCookieManager.shared.applyImportedLogin(memberId: memberId, passHash: passHash,
                                                        igneous: cookies.igneous)
        AccountProfileStore.shared.beginImportedSession()
        warnIfCredentialsNotPersisted()
        AppSettings.shared.isLogin = true
        appState.checkLoginStatus()
        dismiss()
    }
}

#Preview {
    LoginView()
        .environment(AppState())
}
