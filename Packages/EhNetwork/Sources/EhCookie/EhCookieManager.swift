import Foundation

// MARK: - EhCookieManager (对应 Android EhCookieStore.java)
// 管理 E-Hentai / ExHentai 的认证 Cookie

public final class EhCookieManager: @unchecked Sendable {
    public static let shared = EhCookieManager()

    private let storage: HTTPCookieStorage

    /// Cookie 写操作队列 — 匹配 HTTPCookieStorage 内部 XPC 守护进程的 Default QoS，
    /// 避免 User-initiated 线程阻塞在低优先级 XPC 同步上导致优先级反转 (Hang Risk)
    private let writeQueue = DispatchQueue(label: "com.ehviewer.cookie.write", qos: .default)

    public struct SessionRevision: Hashable, Sendable {
        fileprivate let value = UUID()
    }

    private let revisionLock = NSLock()
    private var revision = SessionRevision()
    public var sessionRevision: SessionRevision { revisionLock.withLock { revision } }

    /// Called as the last step of a committed credential mutation.
    @discardableResult
    private func advanceSession() -> SessionRevision {
        revisionLock.withLock {
            revision = SessionRevision()
            return revision
        }
    }

    /// Cancellation and acceptance race only until the writer claims this attempt.
    /// Once claimed, a valid write finishes even if presentation is dismissed.
    public final class ImportAttempt: @unchecked Sendable {
        private enum State { case pending, cancelled, claimed }
        private let lock = NSLock()
        private var state = State.pending

        public init() {}

        public func cancel() {
            lock.withLock {
                if state == .pending { state = .cancelled }
            }
        }

        func claimCommit() -> Bool {
            lock.withLock {
                guard state == .pending else { return false }
                state = .claimed
                return true
            }
        }

        func commit<T>(_ write: () -> T) -> T? {
            guard claimCommit() else { return nil }
            return write()
        }
    }

    // MARK: - Cookie 名称常量

    public static let keyIPBMemberId = "ipb_member_id"
    public static let keyIPBPassHash = "ipb_pass_hash"
    public static let keyIgneous = "igneous"
    public static let keyStarRecentViews = "star"
    public static let keyYay = "yay"
    public static let keyNW = "nw"               // nw=1 跳过内容警告
    public static let keySP = "sp"               // 预览页面偏好
    public static let keyHathPerks = "hath_perks"
    public static let keySK = "sk"               // Session Key
    public static let keyS  = "s"
    public static let keyUConfig = "uconfig"     // 用户配置 (需过滤)

    // MARK: - Host 常量

    public static let domainEhentai = ".e-hentai.org"
    public static let domainExhentai = ".exhentai.org"
    public static let domainForums = "forums.e-hentai.org"

    /// 三个认证 Cookie。它们的持久副本在钥匙串里，Cookie 罐里只放会话副本。
    private static let authCookieNames: Set<String> = [
        keyIPBMemberId, keyIPBPassHash, keyIgneous,
    ]

    private init() {
        storage = HTTPCookieStorage.shared
        // 先把钥匙串里的凭据放回 Cookie 罐——它们是会话 Cookie，
        // 上次进程退出时就没了
        restoreCredentialsFromKeychain()
        // 在初始化时确保 nw=1 已注入
        injectNWCookie()
    }

    // MARK: - 钥匙串凭据

    /// 把当前的认证 Cookie 落到钥匙串。任何写入认证 Cookie 的路径都要调它。
    @discardableResult
    public func persistCredentials() -> Bool {
        guard EhCredentialStore.isAvailable else { return false }
        return EhCredentialStore.save(EhCredentials(
            memberId: memberId,
            passHash: passHash,
            igneous: igneous
        ))
    }

    private func restoreCredentialsFromKeychain() {
        Self.restoreAtStartup(
            canUseStore: EhCredentialStore.isAvailable,
            readCookies: {
                let existing = getCookies(for: Self.domainEhentai)
                return EhCredentials(memberId: existing[Self.keyIPBMemberId],
                                     passHash: existing[Self.keyIPBPassHash],
                                     igneous: igneous)
            },
            save: EhCredentialStore.save,
            load: EhCredentialStore.load,
            retireDurableCookies: removePersistedAuthCookies,
            installSession: rewriteAuthCookiesAsSession
        )
    }

    static func restoreAtStartup(
        canUseStore: Bool,
        readCookies: () -> EhCredentials,
        save: (EhCredentials) -> Bool,
        load: () -> EhCredentials?,
        retireDurableCookies: () -> Void,
        installSession: (EhCredentials) -> Void
    ) {
        guard canUseStore else { return }
        let existing = readCookies()
        if existing.memberId?.isEmpty == false, existing.passHash?.isEmpty == false {
            // The cookie pair takes precedence even if migration is deferred.
            // A failed save must not fall back to a possibly different account.
            _ = commitSession(existing, save: save, retireDurableCookies: retireDurableCookies,
                              installSession: installSession)
            return
        }
        guard let stored = load(), !stored.isEmpty else { return }
        installSession(stored)
    }

    /// Keep the old durable copy until its replacement has committed.
    private static func commitSession(
        _ credentials: EhCredentials,
        save: (EhCredentials) -> Bool,
        retireDurableCookies: () -> Void,
        installSession: (EhCredentials) -> Void
    ) -> Bool {
        guard save(credentials) else { return false }
        retireDurableCookies()
        installSession(credentials)
        return true
    }

    /// 同步写入一个 Cookie。
    ///
    /// setCookie 走的是异步写队列（避免与 HTTPCookieStorage 背后的 XPC 守护
    /// 进程发生优先级反转）。但启动时恢复凭据这条路径上不能异步：
    /// RootView 在 init 里同步读 Cookie 罐来判断登录态，写入还排在队列里
    /// 的话，它看到的就是一个空罐子 —— 明明登录着，App 却显示未登录。
    private func setCookieSync(name: String, value: String, domain: String, path: String = "/") {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name, .value: value, .domain: domain, .path: path, .secure: "TRUE",
        ]
        if Self.authCookieNames.contains(name), EhCredentialStore.isAvailable {
            properties[.discard] = "TRUE"
        } else {
            properties[.expires] = Date.distantFuture
        }
        if let cookie = HTTPCookie(properties: properties) {
            storage.setCookie(cookie)
        }
    }

    /// 用会话 Cookie 的形式重新写入三个认证 Cookie。
    /// 会话 Cookie 不落盘，容器里的 Cookies.binarycookies 因此不再有 pass hash。
    private func rewriteAuthCookiesAsSession(_ creds: EhCredentials) {
        if let memberId = creds.memberId {
            setCookieSync(name: Self.keyIPBMemberId, value: memberId, domain: Self.domainEhentai)
            setCookieSync(name: Self.keyIPBMemberId, value: memberId, domain: Self.domainExhentai)
        }
        if let passHash = creds.passHash {
            setCookieSync(name: Self.keyIPBPassHash, value: passHash, domain: Self.domainEhentai)
            setCookieSync(name: Self.keyIPBPassHash, value: passHash, domain: Self.domainExhentai)
        }
        if let igneous = creds.igneous {
            setCookieSync(name: Self.keyIgneous, value: igneous, domain: Self.domainExhentai)
        }
    }

    /// 确保钥匙串里的凭据已经回到 Cookie 罐里。
    ///
    /// 必须在任何「读 Cookie 判断登录态」的代码之前调用。认证 Cookie 现在是
    /// 会话 Cookie，进程重启后罐子里本来就是空的，全靠这一步补回来；
    /// 而这一步是在 EhCookieManager 的 init 里做的，不主动碰一下这个单例，
    /// 它根本不会被创建。
    /// 供测试直接触发一次恢复（单例在测试进程里早就建好了，
    /// 光碰 shared 不会再跑一次 init）
    public func restoreCredentialsFromKeychainForTesting() {
        writeQueue.sync {
            restoreCredentialsFromKeychain()
            advanceSession()
        }
    }

    public func ensureCredentialsRestored() {
        // 访问 shared 即触发 init → restoreCredentialsFromKeychain（同步）
        _ = Self.shared
    }

    // MARK: - 登录状态检查

    /// 是否已登录 E-Hentai
    public var isSignedIn: Bool {
        let cookies = getCookies(for: Self.domainEhentai)
        return cookies[Self.keyIPBMemberId]?.isEmpty == false
            && cookies[Self.keyIPBPassHash]?.isEmpty == false
    }

    /// 是否拥有 ExHentai 访问权限
    /// 校验 igneous 值有效性 — 排除 "mystery", "0", "", "yay" 等已知失效值 (V-14)
    public var hasExhentaiAccess: Bool {
        let cookies = getCookies(for: Self.domainExhentai)
        guard let _ = cookies[Self.keyIPBMemberId],
              let _ = cookies[Self.keyIPBPassHash],
              let igneous = cookies[Self.keyIgneous] else {
            return false
        }
        // igneous 为空、"mystery"、"0"、"yay" 均表示权限已失效
        let invalidValues: Set<String> = ["mystery", "0", "", "yay"]
        return !invalidValues.contains(igneous.lowercased())
    }

    // MARK: - 读取 Cookie

    /// 获取指定域名的所有 Cookie 键值对
    public func getCookies(for domain: String) -> [String: String] {
        guard let url = URL(string: "https://\(domain.trimmingCharacters(in: .init(charactersIn: ".")))") else {
            return [:]
        }
        let cookies = storage.cookies(for: url) ?? []
        return Dictionary(uniqueKeysWithValues: cookies.map { ($0.name, $0.value) })
    }

    /// Bind a private request to one committed credential snapshot. Automatic
    /// cookie loading later would let a queued request use a different account.
    public func bindingCookies(to request: URLRequest, ifCurrent expected: SessionRevision) -> URLRequest? {
        writeQueue.sync {
            guard sessionRevision == expected, let url = request.url else { return nil }
            var cookies = storage.cookies(for: url) ?? []
            if url.host == "e-hentai.org" {
                cookies.removeAll { $0.name == Self.keyUConfig || $0.name == Self.keyNW }
                if let bypass = HTTPCookie(properties: [.name: Self.keyNW, .value: "1",
                                                       .domain: Self.domainEhentai, .path: "/"]) {
                    cookies.append(bypass)
                }
            }
            var scoped = request
            scoped.httpShouldHandleCookies = false
            scoped.setValue(HTTPCookie.requestHeaderFields(with: cookies)["Cookie"], forHTTPHeaderField: "Cookie")
            return scoped
        }
    }

    /// 获取特定 Cookie 值
    public func getCookie(name: String, for domain: String) -> String? {
        getCookies(for: domain)[name]
    }

    /// 获取 ipb_member_id
    public var memberId: String? {
        getCookie(name: Self.keyIPBMemberId, for: Self.domainEhentai)
    }

    /// 获取 ipb_pass_hash
    public var passHash: String? {
        getCookie(name: Self.keyIPBPassHash, for: Self.domainEhentai)
    }

    /// 获取 igneous
    public var igneous: String? {
        getCookie(name: Self.keyIgneous, for: Self.domainExhentai)
    }

    // MARK: - 写入 Cookie

    /// 设置单个 Cookie
    public func setCookie(name: String, value: String, domain: String, path: String = "/") {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: path,
            .secure: "TRUE",
        ]
        if Self.authCookieNames.contains(name), EhCredentialStore.isAvailable {
            // 认证 Cookie 写成会话 Cookie：不落盘，容器里的
            // Cookies.binarycookies 因此不再有明文 pass hash。
            // 持久副本在钥匙串里，下次启动由它恢复。
            properties[.discard] = "TRUE"
        } else {
            // 钥匙串不可用时退回旧行为（持久 Cookie）。
            // 安全性回到改动前的水平，但登录不会丢——两害相权，
            // 悄悄把用户登出比 Cookie 落盘更糟。
            properties[.expires] = Date.distantFuture
        }
        if let cookie = HTTPCookie(properties: properties) {
            writeQueue.async { [self] in
                storage.setCookie(cookie)
                if Self.authCookieNames.contains(name) { advanceSession() }
            }
        }
    }

    /// Credentials must come from one accepted forum domain in the supplied
    /// attempt's snapshot, never from the app's ambient cookie jar.
    public static func forumLoginPair(in cookies: [HTTPCookie]) -> EhCredentials? {
        let now = Date()
        for domain in [domainForums, "e-hentai.org"] {
            let scoped = cookies.filter {
                $0.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() == domain &&
                    ($0.expiresDate.map { $0 > now } ?? true)
            }
            if let member = scoped.first(where: { $0.name == keyIPBMemberId && !$0.value.isEmpty })?.value,
               let hash = scoped.first(where: { $0.name == keyIPBPassHash && !$0.value.isEmpty })?.value {
                return EhCredentials(memberId: member, passHash: hash)
            }
        }
        return nil
    }

    /// Commit an imported pair on the writer before publishing its exact revision.
    @discardableResult
    public func applyImportedLogin(
        memberId: String, passHash: String, igneous: String?, attempt: ImportAttempt? = nil
    ) async -> SessionRevision? {
        guard !memberId.isEmpty, !passHash.isEmpty else { return nil }
        let authority = attempt ?? ImportAttempt()
        let committed = await withCheckedContinuation { (continuation: CheckedContinuation<SessionRevision?, Never>) in
            writeQueue.async { [self] in
                let result = authority.commit {
                    removePersistedAuthCookies()
                    let credentials = EhCredentials(memberId: memberId, passHash: passHash, igneous: igneous)
                    // Write the supplied values together; do not read a stale cookie jar.
                    Self.credentialPersistenceFailed =
                        !EhCredentialStore.isAvailable || !EhCredentialStore.save(credentials)
                    rewriteAuthCookiesAsSession(credentials)
                    return advanceSession()
                }
                continuation.resume(returning: result)
            }
        }
        if committed != nil { injectNWCookie() }
        return committed
    }

    /// Authentication acquisition uses private stores and submits its fresh pair
    /// through the writer. This migration remains for pre-existing shared cookies.
    @discardableResult
    public func secureAuthCookies() -> Bool {
        writeQueue.sync {
            let creds = EhCredentials(memberId: memberId, passHash: passHash, igneous: igneous)
            guard !creds.isEmpty else { return false }

            // 钥匙串用不上时保持持久 Cookie（否则重启即登出），不要改写
            guard EhCredentialStore.isAvailable else { return false }

            guard Self.commitSession(creds, save: EhCredentialStore.save,
                                     retireDurableCookies: removePersistedAuthCookies,
                                     installSession: rewriteAuthCookiesAsSession) else {
                Self.credentialPersistenceFailed = true
                return false
            }
            advanceSession()
            return true
        }
    }

    /// 钥匙串明明可用却写失败过。登录流程读它，好让用户知道
    /// 「这次登录可能撑不过重启」，而不是下次打开 App 莫名其妙变成未登录。
    public nonisolated(unsafe) static var credentialPersistenceFailed = false

    /// 删掉罐子里所有认证 Cookie（三个域名）
    private func removePersistedAuthCookies() {
        for domain in [Self.domainEhentai, Self.domainExhentai, Self.domainForums] {
            let host = domain.trimmingCharacters(in: .init(charactersIn: "."))
            guard let url = URL(string: "https://\(host)") else { continue }
            let doomed = (storage.cookies(for: url) ?? [])
                .filter { Self.authCookieNames.contains($0.name) }
            for cookie in doomed { storage.deleteCookie(cookie) }
        }
    }

    /// 注入 nw=1 Cookie (对应 Android EhCookieStore 中的硬编码 nw=1)
    /// 跳过画廊的内容警告页面
    public func injectNWCookie() {
        setCookie(name: Self.keyNW, value: "1", domain: Self.domainEhentai)
        setCookie(name: Self.keyNW, value: "1", domain: Self.domainExhentai)
    }

    // MARK: - Cookie 请求拦截 (对应 Android EhCookieStore.loadForRequest)

    /// 应用请求前 Cookie 清洁: 确保 nw=1 存在，移除 uconfig
    /// 应在每次请求前调用（对应 Android 的 loadForRequest() 覆写）
    /// 应用请求前 Cookie 清洁
    /// 严格对齐 Android EhCookieStore.loadForRequest:
    ///   - 仅对 e-hentai.org 做 nw=1 注入 + uconfig 过滤
    ///   - ExHentai 不做任何过滤 (Android L87: checkTips = domainMatch(url, DOMAIN_E))
    public func sanitizeCookiesForRequest(url: URL) {
        guard let host = url.host else { return }

        // Android: checkTips = domainMatch(url, DOMAIN_E)  —— 仅 E 站
        let isEh = host.hasSuffix("e-hentai.org")
        guard isEh else { return }  // ExHentai 不做过滤

        let cookies = storage.cookies(for: url) ?? []

        // 确保 nw=1 存在 (对应 Android 每次请求注入 sTipsCookie)
        let hasNW = cookies.contains { $0.name == Self.keyNW && $0.value == "1" }
        if !hasNW {
            setCookie(name: Self.keyNW, value: "1", domain: Self.domainEhentai)
        }

        // 移除 uconfig cookie (对应 Android EhCookieStore L97: if KEY_UCONFIG.equals(name) continue)
        let uconfigCookies = cookies.filter { $0.name == Self.keyUConfig }
        if !uconfigCookies.isEmpty {
            writeQueue.async { [storage] in
                for cookie in uconfigCookies {
                    storage.deleteCookie(cookie)
                }
            }
        }
    }

    // MARK: - 清除 Cookie

    /// 登出: 清除所有 EH/EX Cookie
    public func signOut() {
        writeQueue.sync { removeAccount() }
    }

    public func signOutAndWait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writeQueue.async { [self] in
                removeAccount()
                continuation.resume()
            }
        }
    }

    private func removeAccount() {
        for domain in [Self.domainEhentai, Self.domainExhentai, Self.domainForums] {
            let host = domain.trimmingCharacters(in: .init(charactersIn: "."))
            guard let url = URL(string: "https://\(host)") else { continue }
            for cookie in storage.cookies(for: url) ?? [] { storage.deleteCookie(cookie) }
        }
        EhCredentialStore.clear()
        advanceSession()
    }

    /// A delayed rejection can invalidate only the credentials in use when
    /// that request began. Check and write both storage copies in one turn.
    public func clearRestrictedAccess(ifCurrent expected: SessionRevision) -> SessionRevision? {
        writeQueue.sync {
            guard sessionRevision == expected, isSignedIn,
                  let url = URL(string: "https://exhentai.org") else { return nil }
            if var credentials = EhCredentialStore.load() {
                credentials.igneous = nil
                guard EhCredentialStore.save(credentials) else { return nil }
            }
            for cookie in storage.cookies(for: url) ?? [] where cookie.name == Self.keyIgneous {
                storage.deleteCookie(cookie)
            }
            return advanceSession()
        }
    }

    /// 清除指定域名的所有 Cookie
    public func clearCookies(for domain: String) {
        guard let url = URL(string: "https://\(domain.trimmingCharacters(in: .init(charactersIn: ".")))") else {
            return
        }
        let cookies = storage.cookies(for: url) ?? []
        if !cookies.isEmpty {
            writeQueue.async { [storage] in
                for cookie in cookies {
                    storage.deleteCookie(cookie)
                }
            }
        }
    }

    // MARK: - 导入/导出 (用于备份恢复)

    /// 导出所有 EH 相关 Cookie
    public func exportCookies() -> [CookieData] {
        let domains = [Self.domainEhentai, Self.domainExhentai, Self.domainForums]
        var result: [CookieData] = []
        for domain in domains {
            guard let url = URL(string: "https://\(domain.trimmingCharacters(in: .init(charactersIn: ".")))") else {
                continue
            }
            let cookies = storage.cookies(for: url) ?? []
            for cookie in cookies {
                result.append(CookieData(
                    name: cookie.name,
                    value: cookie.value,
                    domain: cookie.domain,
                    path: cookie.path
                ))
            }
        }
        return result
    }

    /// 导入 Cookie
    public func importCookies(_ cookies: [CookieData]) {
        for data in cookies {
            setCookie(name: data.name, value: data.value, domain: data.domain, path: data.path)
        }
    }
}

// MARK: - Cookie 数据模型

public struct CookieData: Codable, Sendable {
    public var name: String
    public var value: String
    public var domain: String
    public var path: String

    public init(name: String, value: String, domain: String, path: String = "/") {
        self.name = name; self.value = value; self.domain = domain; self.path = path
    }
}
