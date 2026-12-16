import Foundation

// MARK: - 全局设置系统 (对应 Android Settings.java)
//
// 审计说明 S-1:
// 原设计中所有属性均标记 @ObservationIgnored，导致 @Observable 完全失效。
// SwiftUI View 读取这些属性时不会被 observation tracking 捕获，设置变化不触发 UI 刷新。
//
// 修复策略:
// - 需要实时 UI 联动的属性 (listMode, showJpnTitle 等) 改为支持 observation
//   使用 access/withMutation 包裹 UserDefaults 读写，让 @Observable 正常追踪
// - 不影响 UI 的纯后台配置保持 @ObservationIgnored
//   避免不必要的 View 重绘

@Observable
public final class AppSettings: @unchecked Sendable {
    public static let shared = AppSettings()

    // ──────────────────────────────────────────
    // MARK: - 辅助方法: UserDefaults 读写 + Observation 桥接
    // ──────────────────────────────────────────
    
    // Computed UserDefaults preferences do not get observation from the
    // macro automatically. These helpers keep settings controls and their
    // dependent rows in sync without introducing a second source of truth.
    private func readPreference<Value>(_ keyPath: KeyPath<AppSettings, Value>, _ read: () -> Value) -> Value {
        trackPreference(keyPath)
        return read()
    }

    @ObservationIgnored private var backupRestoreSignal: Bool { false }

    private func trackPreference<Value>(_ keyPath: KeyPath<AppSettings, Value>) {
        access(keyPath: keyPath)
        access(keyPath: \.backupRestoreSignal)
    }

    /// Bulk restore writes the validated snapshot directly to defaults. Notify
    /// existing observers once, after the entire new snapshot is readable.
    @MainActor
    func publishBackupRestore() {
        withMutation(keyPath: \.backupRestoreSignal) {}
    }

    private func updatePreference<Value>(_ keyPath: KeyPath<AppSettings, Value>, _ write: () -> Void) {
        withMutation(keyPath: keyPath, write)
    }

    /// 读取 UserDefaults 并触发 observation access
    @ObservationIgnored
    private let _defaults: UserDefaults

    // MARK: - 站点选择 (UI 联动)
    public var gallerySite: EhSite {
        get {
            trackPreference(\.gallerySite)
            return EhSite(rawValue: _defaults.integer(forKey: "gallery_site")) ?? .eHentai
        }
        set {
            guard newValue.rawValue != _defaults.integer(forKey: "gallery_site") else { return }
            withMutation(keyPath: \.gallerySite) {
                _defaults.set(newValue.rawValue, forKey: "gallery_site")
            }
        }
    }

    // MARK: - 网络
    // 注意: Domain Fronting 在 iOS/macOS 的 URLSession 中无法正确工作
    // (URL 域名替换为 IP 会破坏 TLS SNI，导致 Cloudflare 返回错误证书)
    // Android OkHttp 的 Dns 接口在 socket 层替换 IP 不影响 TLS，但 URLSession 无此机制
    // 因此该选项默认关闭，依赖系统 DNS / 代理 / VPN 解析域名
    public var domainFronting: Bool {
        get { readPreference(\.domainFronting) { _defaults.object(forKey: "domain_fronting") as? Bool ?? false } }
        set { updatePreference(\.domainFronting) { _defaults.set(newValue, forKey: "domain_fronting") } }
    }

    public var dnsOverHttps: Bool {
        get { readPreference(\.dnsOverHttps) { _defaults.bool(forKey: "dns_over_https") } }
        set { updatePreference(\.dnsOverHttps) { _defaults.set(newValue, forKey: "dns_over_https") } }
    }

    public var builtInHosts: Bool {
        get { readPreference(\.builtInHosts) { _defaults.object(forKey: "built_in_hosts") as? Bool ?? false } }
        set { updatePreference(\.builtInHosts) { _defaults.set(newValue, forKey: "built_in_hosts") } }
    }

    // MARK: - 下载
    public var multiThreadDownload: Int {
        get { readPreference(\.multiThreadDownload) { max(1, min(10, _defaults.integer(forKey: "multi_thread_download"))) } }
        set { updatePreference(\.multiThreadDownload) { _defaults.set(max(1, min(10, newValue)), forKey: "multi_thread_download") } }
    }

    public var preloadImage: Int {
        get { readPreference(\.preloadImage) { _defaults.object(forKey: "preload_image") as? Int ?? 5 } }
        set { updatePreference(\.preloadImage) { _defaults.set(newValue, forKey: "preload_image") } }
    }

    public var downloadListPagination: Bool {
        get { readPreference(\.downloadListPagination) {
            _defaults.object(forKey: "download_list_pagination") == nil || _defaults.bool(forKey: "download_list_pagination")
        } }
        set { updatePreference(\.downloadListPagination) { _defaults.set(newValue, forKey: "download_list_pagination") } }
    }

    public static let downloadPageSizes = [50, 100, 200, 300, 500]

    public var downloadPageSize: Int {
        get { readPreference(\.downloadPageSize) {
            let size = _defaults.integer(forKey: "download_page_size")
            return Self.downloadPageSizes.contains(size) ? size : Self.downloadPageSizes[0]
        } }
        set {
            guard Self.downloadPageSizes.contains(newValue) else { return }
            updatePreference(\.downloadPageSize) { _defaults.set(newValue, forKey: "download_page_size") }
        }
    }

    public var downloadOrderAscending: Bool {
        get { readPreference(\.downloadOrderAscending) { _defaults.object(forKey: "download_order_asc") as? Bool ?? true } }
        set { updatePreference(\.downloadOrderAscending) { _defaults.set(newValue, forKey: "download_order_asc") } }
    }

    public var downloadDelay: Int {
        get { readPreference(\.downloadDelay) { _defaults.integer(forKey: "download_delay") } }
        set { updatePreference(\.downloadDelay) { _defaults.set(newValue, forKey: "download_delay") } }
    }

    /// 阅读时同步下载 — 浏览未下载的画廊时，把看过的图片顺手存进下载目录
    /// (对齐 Android 上游 2026-06-16 `sync_download_while_reading`，默认关闭)
    public var syncDownloadWhileReading: Bool {
        get { readPreference(\.syncDownloadWhileReading) { _defaults.bool(forKey: "sync_download_while_reading") } }
        set { updatePreference(\.syncDownloadWhileReading) { _defaults.set(newValue, forKey: "sync_download_while_reading") } }
    }

    /// Android download_timeout_entries_values. A saved value outside them (an older
    /// Apple choice such as 60) is also shown, so opening Settings never rewrites it.
    public static func downloadTimeoutChoices(current: Int) -> [Int] {
        Array(Set([0, 10, 30, 50, 100, 200, 300, current])).sorted()
    }

    /// Android Settings.getDownloadTimeout: a whole-call limit per image in seconds,
    /// 0 (the default) for none.
    public var downloadTimeout: Int {
        get { readPreference(\.downloadTimeout) { min(300, max(0, _defaults.object(forKey: "download_timeout") as? Int ?? 0)) } }
        set { updatePreference(\.downloadTimeout) { _defaults.set(min(300, max(0, newValue)), forKey: "download_timeout") } }
    }

    @ObservationIgnored
    public var downloadOriginImage: Bool {
        get { _defaults.bool(forKey: "download_origin_image") }
        set { _defaults.set(newValue, forKey: "download_origin_image") }
    }

    /// Default for newly submitted downloads, independent of browser/reader settings.
    public var defaultDownloadQuality: DownloadQuality {
        get {
            trackPreference(\.defaultDownloadQuality)
            if let raw = _defaults.string(forKey: "default_download_quality"),
               let quality = DownloadQuality(rawValue: raw) { return quality }
            return downloadOriginImage ? .original : DownloadQuality(rawValue: imageResolution.rawValue) ?? .auto
        }
        set {
            withMutation(keyPath: \.defaultDownloadQuality) {
                _defaults.set(newValue.rawValue, forKey: "default_download_quality")
            }
        }
    }

    /// Site image resolution used by online reading. Download tasks use their
    /// own snapshotted preference and isolated site session.
    public var imageResolution: ImageResolution {
        get {
            trackPreference(\.imageResolution)
            let raw = _defaults.string(forKey: "image_resolution") ?? "a"
            return ImageResolution(rawValue: raw) ?? .auto
        }
        set {
            guard newValue != imageResolution else { return }
            // A user who has never opened download settings should keep their
            // inherited default even when changing online reading resolution.
            if _defaults.string(forKey: "default_download_quality").flatMap(DownloadQuality.init(rawValue:)) == nil {
                let inherited = defaultDownloadQuality
                defaultDownloadQuality = inherited
            }
            withMutation(keyPath: \.imageResolution) {
                _defaults.set(newValue.rawValue, forKey: "image_resolution")
            }
        }
    }

    // MARK: - 缓存
    public var readCacheSize: Int {
        get {
            readPreference(\.readCacheSize) {
                let v = _defaults.object(forKey: "read_cache_size") as? Int ?? 320
                return max(40, min(640, v))
            }
        }
        set { updatePreference(\.readCacheSize) { _defaults.set(max(40, min(640, newValue)), forKey: "read_cache_size") } }
    }

    // MARK: - 外观 (UI 联动)
    public var listMode: ListMode {
        get {
            trackPreference(\.listMode)
            return ListMode(rawValue: _defaults.integer(forKey: "list_mode")) ?? .list
        }
        set {
            guard newValue.rawValue != _defaults.integer(forKey: "list_mode") else { return }
            withMutation(keyPath: \.listMode) {
                _defaults.set(newValue.rawValue, forKey: "list_mode")
            }
        }
    }

    public var showJpnTitle: Bool {
        get {
            trackPreference(\.showJpnTitle)
            return _defaults.bool(forKey: "show_jpn_title")
        }
        set {
            guard newValue != _defaults.bool(forKey: "show_jpn_title") else { return }
            withMutation(keyPath: \.showJpnTitle) {
                _defaults.set(newValue, forKey: "show_jpn_title")
            }
        }
    }

    // MARK: - 用户身份 (UI 联动)
    public var displayName: String? {
        get {
            trackPreference(\.displayName)
            return _defaults.string(forKey: "display_name")
        }
        set {
            guard newValue != _defaults.string(forKey: "display_name") else { return }
            withMutation(keyPath: \.displayName) {
                _defaults.set(newValue, forKey: "display_name")
            }
        }
    }

    public var userId: String? {
        get {
            trackPreference(\.userId)
            return _defaults.string(forKey: "user_id")
        }
        set {
            guard newValue != _defaults.string(forKey: "user_id") else { return }
            withMutation(keyPath: \.userId) {
                _defaults.set(newValue, forKey: "user_id")
            }
        }
    }

    public var avatar: String? {
        get {
            trackPreference(\.avatar)
            return _defaults.string(forKey: "avatar")
        }
        set {
            guard newValue != _defaults.string(forKey: "avatar") else { return }
            withMutation(keyPath: \.avatar) {
                _defaults.set(newValue, forKey: "avatar")
            }
        }
    }

    // MARK: - 外观 (UI 联动)
    public static let themeKey = "theme"
    public var theme: Int {
        get {
            trackPreference(\.theme)
            return _defaults.integer(forKey: Self.themeKey)
        }
        set {
            guard newValue != _defaults.integer(forKey: Self.themeKey) else { return }
            withMutation(keyPath: \.theme) {
                _defaults.set(newValue, forKey: Self.themeKey)
            }
        }
    }

    /// 订阅 (Android `launch_page` 1). Apple stored 1 for 热门 before it offered 订阅.
    public static let launchPageSubscription = 6

    public var launchPage: Int {
        get {
            trackPreference(\.launchPage)
            return _defaults.integer(forKey: "launch_page")
        }
        set {
            guard newValue != _defaults.integer(forKey: "launch_page") else { return }
            withMutation(keyPath: \.launchPage) {
                _defaults.set(newValue, forKey: "launch_page")
            }
        }
    }

    public var thumbSize: Int {
        get { readPreference(\.thumbSize) { _defaults.object(forKey: "thumb_size") as? Int ?? 1 } }
        set { updatePreference(\.thumbSize) { _defaults.set(newValue, forKey: "thumb_size") } }
    }

    public var showGalleryPages: Bool {
        get {
            trackPreference(\.showGalleryPages)
            return _defaults.bool(forKey: "show_gallery_pages")
        }
        set {
            guard newValue != _defaults.bool(forKey: "show_gallery_pages") else { return }
            withMutation(keyPath: \.showGalleryPages) {
                _defaults.set(newValue, forKey: "show_gallery_pages")
            }
        }
    }

    public var showTagTranslations: Bool {
        get {
            trackPreference(\.showTagTranslations)
            return _defaults.object(forKey: "show_tag_translations") as? Bool ?? true
        }
        set {
            let current = _defaults.object(forKey: "show_tag_translations") as? Bool ?? true
            guard newValue != current else { return }
            withMutation(keyPath: \.showTagTranslations) {
                _defaults.set(newValue, forKey: "show_tag_translations")
            }
        }
    }

    public var showGalleryComment: Bool {
        get {
            trackPreference(\.showGalleryComment)
            return _defaults.object(forKey: "show_gallery_comment") as? Bool ?? true
        }
        set {
            let current = _defaults.object(forKey: "show_gallery_comment") as? Bool ?? true
            guard newValue != current else { return }
            withMutation(keyPath: \.showGalleryComment) {
                _defaults.set(newValue, forKey: "show_gallery_comment")
            }
        }
    }

    public var showGalleryRating: Bool {
        get {
            trackPreference(\.showGalleryRating)
            return _defaults.object(forKey: "show_gallery_rating") as? Bool ?? true
        }
        set {
            let current = _defaults.object(forKey: "show_gallery_rating") as? Bool ?? true
            guard newValue != current else { return }
            withMutation(keyPath: \.showGalleryRating) {
                _defaults.set(newValue, forKey: "show_gallery_rating")
            }
        }
    }

    public var showReadProgress: Bool {
        get {
            trackPreference(\.showReadProgress)
            return _defaults.object(forKey: "show_read_progress") as? Bool ?? true
        }
        set {
            let current = _defaults.object(forKey: "show_read_progress") as? Bool ?? true
            guard newValue != current else { return }
            withMutation(keyPath: \.showReadProgress) {
                _defaults.set(newValue, forKey: "show_read_progress")
            }
        }
    }

    /// 大屏幕列表布局模式 (对齐 Android: 0=自适应双栏, 1=全宽单列表)
    public var wideScreenListMode: Int {
        get { readPreference(\.wideScreenListMode) { _defaults.integer(forKey: "wide_screen_list_mode") } }
        set { updatePreference(\.wideScreenListMode) { _defaults.set(newValue, forKey: "wide_screen_list_mode") } }
    }

    public var showEhEvents: Bool {
        get { readPreference(\.showEhEvents) { _defaults.object(forKey: "show_eh_events") as? Bool ?? true } }
        set { updatePreference(\.showEhEvents) { _defaults.set(newValue, forKey: "show_eh_events") } }
    }

    public var showEhLimits: Bool {
        get { readPreference(\.showEhLimits) { _defaults.object(forKey: "show_eh_limits") as? Bool ?? true } }
        set { updatePreference(\.showEhLimits) { _defaults.set(newValue, forKey: "show_eh_limits") } }
    }

    // MARK: - 过滤 / 搜索
    public var defaultCategories: Int {
        get { readPreference(\.defaultCategories) { _defaults.object(forKey: "default_categories") as? Int ?? 0x3FF } }
        set { updatePreference(\.defaultCategories) { _defaults.set(newValue, forKey: "default_categories") } }
    }

    public var excludedTagNamespaces: Int {
        get { readPreference(\.excludedTagNamespaces) { _defaults.integer(forKey: "excluded_tag_namespaces") } }
        set { updatePreference(\.excludedTagNamespaces) { _defaults.set(newValue, forKey: "excluded_tag_namespaces") } }
    }

    public var excludedLanguages: String? {
        get { readPreference(\.excludedLanguages) { _defaults.string(forKey: "excluded_languages") } }
        set { updatePreference(\.excludedLanguages) { _defaults.set(newValue, forKey: "excluded_languages") } }
    }

    public var cellularNetworkWarning: Bool {
        get { readPreference(\.cellularNetworkWarning) { _defaults.bool(forKey: "cellular_network_warning") } }
        set { updatePreference(\.cellularNetworkWarning) { _defaults.set(newValue, forKey: "cellular_network_warning") } }
    }

    // MARK: - 阅读器
    public var readingDirection: Int {
        get { readPreference(\.readingDirection) { _defaults.object(forKey: "reading_direction") as? Int ?? 1 } }
        set { updatePreference(\.readingDirection) { _defaults.set(newValue, forKey: "reading_direction") } }
    }

    public var pageScaling: Int {
        get { readPreference(\.pageScaling) { _defaults.object(forKey: "page_scaling") as? Int ?? 3 } }
        set { updatePreference(\.pageScaling) { _defaults.set(newValue, forKey: "page_scaling") } }
    }

    public var startPosition: Int {
        get { readPreference(\.startPosition) { _defaults.object(forKey: "start_position") as? Int ?? 1 } }
        set { updatePreference(\.startPosition) { _defaults.set(newValue, forKey: "start_position") } }
    }

    public var keepScreenOn: Bool {
        get {
            trackPreference(\.keepScreenOn)
            return _defaults.bool(forKey: "keep_screen_on")
        }
        set {
            withMutation(keyPath: \.keepScreenOn) {
                _defaults.set(newValue, forKey: "keep_screen_on")
            }
        }
    }

    public var readingFullscreen: Bool {
        get { readPreference(\.readingFullscreen) { _defaults.object(forKey: "reading_fullscreen") as? Bool ?? true } }
        set { updatePreference(\.readingFullscreen) { _defaults.set(newValue, forKey: "reading_fullscreen") } }
    }

    public var showClock: Bool {
        get { readPreference(\.showClock) { _defaults.object(forKey: "gallery_show_clock") as? Bool ?? true } }
        set { updatePreference(\.showClock) { _defaults.set(newValue, forKey: "gallery_show_clock") } }
    }

    public var showProgress: Bool {
        get { readPreference(\.showProgress) { _defaults.object(forKey: "gallery_show_progress") as? Bool ?? true } }
        set { updatePreference(\.showProgress) { _defaults.set(newValue, forKey: "gallery_show_progress") } }
    }

    public var showBattery: Bool {
        get { readPreference(\.showBattery) { _defaults.object(forKey: "gallery_show_battery") as? Bool ?? true } }
        set { updatePreference(\.showBattery) { _defaults.set(newValue, forKey: "gallery_show_battery") } }
    }

    public var customScreenLightness: Bool {
        get { readPreference(\.customScreenLightness) { _defaults.bool(forKey: "custom_screen_lightness") } }
        set { updatePreference(\.customScreenLightness) { _defaults.set(newValue, forKey: "custom_screen_lightness") } }
    }

    /// 屏幕亮度 (`screen_lightness`, SeekBar max 200): at 100 or below the reader dims the
    /// page with a black mask over the lowest backlight; above 100 it raises the backlight.
    public static let screenLightnessRange = 0...200

    public var screenLightness: Int {
        get { readPreference(\.screenLightness) { _defaults.object(forKey: "screen_lightness") as? Int ?? 50 } }
        set { updatePreference(\.screenLightness) { _defaults.set(newValue, forKey: "screen_lightness") } }
    }

    // MARK: - 阅读器 (新增)

    /// 音量键翻页
    public var volumePage: Bool {
        get {
            trackPreference(\.volumePage)
            return _defaults.bool(forKey: "volume_page")
        }
        set {
            guard newValue != _defaults.bool(forKey: "volume_page") else { return }
            withMutation(keyPath: \.volumePage) { _defaults.set(newValue, forKey: "volume_page") }
        }
    }

    /// 反转音量键
    public var reverseVolumePage: Bool {
        get { readPreference(\.reverseVolumePage) { _defaults.bool(forKey: "reverse_volume_page") } }
        set { updatePreference(\.reverseVolumePage) { _defaults.set(newValue, forKey: "reverse_volume_page") } }
    }

    /// 显示页面间距
    public var showPageInterval: Bool {
        get { readPreference(\.showPageInterval) { _defaults.object(forKey: "show_page_interval") as? Bool ?? true } }
        set { updatePreference(\.showPageInterval) { _defaults.set(newValue, forKey: "show_page_interval") } }
    }

    /// 屏幕方向 (0=系统默认, 1=竖屏, 2=横屏; Android's 3=自动旋转 reads as 系统默认)
    public var screenRotation: Int {
        get { readPreference(\.screenRotation) { _defaults.integer(forKey: "screen_rotation") } }
        set { updatePreference(\.screenRotation) { _defaults.set(newValue, forKey: "screen_rotation") } }
    }

    // Preserve intervals from existing Apple installs and backup archives.
    public static let autoPageIntervalRange = 0...15
    /// read_settings.xml's SeekBar: 0 to 15 (0 keeps auto-turn idle, as on Android).
    public static let autoPageSliderRange = autoPageIntervalRange
    public static let defaultAutoPageInterval = 2
    static let autoPageIntervalKey = "auto_page_interval"

    static func validAutoPageInterval(_ value: Int?) -> Int {
        guard let value, autoPageIntervalRange.contains(value) else { return defaultAutoPageInterval }
        return value
    }

    /// 自动翻页延迟 (秒)。旧版导入可能已存入不安全的值，读取时也校验。
    public var autoPageInterval: Int {
        get { readPreference(\.autoPageInterval) {
            Self.validAutoPageInterval(_defaults.object(forKey: Self.autoPageIntervalKey) as? Int)
        } }
        set { updatePreference(\.autoPageInterval) {
            _defaults.set(Self.validAutoPageInterval(newValue), forKey: Self.autoPageIntervalKey)
        } }
    }

    /// 色彩滤镜 (护眼模式)
    public var colorFilter: Bool {
        get { readPreference(\.colorFilter) { _defaults.bool(forKey: "color_filter") } }
        set { updatePreference(\.colorFilter) { _defaults.set(newValue, forKey: "color_filter") } }
    }

    /// Complete ARGB value, including the opacity set by the reader slider.
    public static let colorFilterColorKey = "color_filter_color"

    public var colorFilterColor: Int {
        get { readPreference(\.colorFilterColor) { _defaults.object(forKey: Self.colorFilterColorKey) as? Int ?? 0x20000000 } }
        set { updatePreference(\.colorFilterColor) { _defaults.set(newValue, forKey: Self.colorFilterColorKey) } }
    }

    // MARK: - 收藏
    @ObservationIgnored
    public var recentFavCat: Int {
        get { _defaults.object(forKey: "recent_fav_cat") as? Int ?? -1 }
        set { _defaults.set(newValue, forKey: "recent_fav_cat") }
    }

    public var defaultFavSlot: Int {
        get { readPreference(\.defaultFavSlot) { _defaults.object(forKey: "default_favorite_2") as? Int ?? -2 } }
        set { updatePreference(\.defaultFavSlot) { _defaults.set(newValue, forKey: "default_favorite_2") } }
    }

    /// 收藏夹名称 (0-9)
    public func favCatName(_ index: Int) -> String {
        _defaults.string(forKey: "fav_cat_\(index)") ?? "Favorites \(index)"
    }

    public func setFavCatName(_ index: Int, _ name: String) {
        _defaults.set(name, forKey: "fav_cat_\(index)")
    }

    /// 收藏夹计数 (0-9)
    public func favCount(_ index: Int) -> Int {
        _defaults.integer(forKey: "fav_count_\(index)")
    }

    public func setFavCount(_ index: Int, _ count: Int) {
        _defaults.set(count, forKey: "fav_count_\(index)")
    }

    // MARK: - 下载
    @ObservationIgnored
    public var recentDownloadLabel: String? {
        get { _defaults.string(forKey: "recent_download_label") }
        set { _defaults.set(newValue, forKey: "recent_download_label") }
    }

    public var hasDefaultDownloadLabel: Bool {
        get { readPreference(\.hasDefaultDownloadLabel) { _defaults.bool(forKey: "has_default_download_label") } }
        set { updatePreference(\.hasDefaultDownloadLabel) { _defaults.set(newValue, forKey: "has_default_download_label") } }
    }

    public var defaultDownloadLabel: String? {
        get { readPreference(\.defaultDownloadLabel) { _defaults.string(forKey: "default_download_label") } }
        set { updatePreference(\.defaultDownloadLabel) { _defaults.set(newValue, forKey: "default_download_label") } }
    }

    /// 是否启用灵动岛 (Live Activity) 显示下载进度 (仅 iOS)
    public var showLiveActivity: Bool {
        get { readPreference(\.showLiveActivity) { _defaults.object(forKey: "show_live_activity") as? Bool ?? true } }
        set { updatePreference(\.showLiveActivity) { _defaults.set(newValue, forKey: "show_live_activity") } }
    }

    // MARK: - 首次启动引导
    
    /// 是否需要显示 18+ 警告 (首次启动时显示) — UI 联动
    public var showWarning: Bool {
        get {
            trackPreference(\.showWarning)
            return _defaults.object(forKey: "show_warning") as? Bool ?? true
        }
        set {
            let current = _defaults.object(forKey: "show_warning") as? Bool ?? true
            guard newValue != current else { return }
            withMutation(keyPath: \.showWarning) {
                _defaults.set(newValue, forKey: "show_warning")
            }
        }
    }
    
    /// 是否已选择站点 (首次启动引导) — UI 联动
    public var hasSelectedSite: Bool {
        get {
            trackPreference(\.hasSelectedSite)
            return _defaults.bool(forKey: "has_selected_site")
        }
        set {
            guard newValue != _defaults.bool(forKey: "has_selected_site") else { return }
            withMutation(keyPath: \.hasSelectedSite) {
                _defaults.set(newValue, forKey: "has_selected_site")
            }
        }
    }

    /// 是否跳过登录 (游客模式) — UI 联动
    public var skipSignIn: Bool {
        get {
            trackPreference(\.skipSignIn)
            return _defaults.bool(forKey: "skip_sign_in")
        }
        set {
            guard newValue != _defaults.bool(forKey: "skip_sign_in") else { return }
            withMutation(keyPath: \.skipSignIn) {
                _defaults.set(newValue, forKey: "skip_sign_in")
            }
        }
    }

    // MARK: - 隐私安全 (UI 联动)
    public var enableSecurity: Bool {
        get {
            trackPreference(\.enableSecurity)
            return _defaults.bool(forKey: "enable_secure")
        }
        set {
            guard newValue != _defaults.bool(forKey: "enable_secure") else { return }
            withMutation(keyPath: \.enableSecurity) {
                _defaults.set(newValue, forKey: "enable_secure")
            }
        }
    }
    
    /// 安全延迟时间 (秒) - 应用进入后台后多久需要重新认证
    public var securityDelay: Int {
        get { readPreference(\.securityDelay) { _defaults.object(forKey: "security_delay") as? Int ?? 0 } }
        set { updatePreference(\.securityDelay) { _defaults.set(newValue, forKey: "security_delay") } }
    }

    // MARK: - 高级
    public var saveParseErrorBody: Bool {
        get { readPreference(\.saveParseErrorBody) { _defaults.bool(forKey: "save_parse_error_body") } }
        set { updatePreference(\.saveParseErrorBody) { _defaults.set(newValue, forKey: "save_parse_error_body") } }
    }

    /// Android `save_crash_log` (default off): write a crash report into the app's logs.
    public var saveCrashLog: Bool {
        get { readPreference(\.saveCrashLog) { _defaults.bool(forKey: Self.saveCrashLogKey) } }
        set { updatePreference(\.saveCrashLog) { _defaults.set(newValue, forKey: Self.saveCrashLogKey) } }
    }
    public static let saveCrashLogKey = "save_crash_log"

    public var historyInfoSize: Int {
        get { readPreference(\.historyInfoSize) { max(100, _defaults.object(forKey: "history_info_size") as? Int ?? 100) } }
        set { updatePreference(\.historyInfoSize) { _defaults.set(max(100, newValue), forKey: "history_info_size") } }
    }

    // MARK: - Android 对齐: 附加设置

    public static let detailCardWidthKey = "detail_card_width"
    public static let detailCardWidthRange = 0...1
    /// The retired iOS detail-cover size (常规 / 大号). Android's detail cover has one size, so
    /// the setting is gone; older backups still carry the key, and restore ignores it.
    public static let retiredDetailCoverSizeKey = "detail_size"

    /// 缩略图分辨率 (对齐 Android Settings.KEY_THUMB_RESOLUTION; 0=normal, 1=large)
    public var thumbResolution: Int {
        get { readPreference(\.thumbResolution) { _defaults.integer(forKey: "thumb_resolution") } }
        set { updatePreference(\.thumbResolution) { _defaults.set(newValue, forKey: "thumb_resolution") } }
    }

    /// 修复缩略图链接 (对齐 Android Settings.KEY_FIX_THUMB_URL)
    public var fixThumbUrl: Bool {
        get { readPreference(\.fixThumbUrl) { _defaults.bool(forKey: "fix_thumb_url") } }
        set { updatePreference(\.fixThumbUrl) { _defaults.set(newValue, forKey: "fix_thumb_url") } }
    }

    /// 内置 ExHentai Hosts (对齐 Android Settings.KEY_BUILT_IN_HOSTS_EX)
    public var builtExHosts: Bool {
        get { readPreference(\.builtExHosts) { _defaults.object(forKey: "built_ex_hosts") as? Bool ?? false } }
        set { updatePreference(\.builtExHosts) { _defaults.set(newValue, forKey: "built_ex_hosts") } }
    }

    public static let secureScreenKey = "secure_screen"

    /// 隐私遮罩（对齐 Android privacy_settings.xml 的 enable_secure，默认关闭）。
    ///
    /// Android 那边是给窗口加 FLAG_SECURE：既禁截屏，也让最近任务里的预览图变空白。
    /// iOS 拦不住截屏（系统不给 App 这个权限），但**能**挡住 App 切换器里的
    /// 那张快照——系统在 App 失活的瞬间截图，只要那一刻界面被盖住，
    /// 切换器里就是遮罩而不是正在看的内容。对这个 App 来说，
    /// 切换器缩略图恰恰是最容易被旁人瞥见的地方，应用锁挡不住它。
    ///
    /// ⚠️ 键名是 `secure_screen` 而不是 Android 那边的 `enable_secure`：
    /// 本项目里 `enable_secure` 早就被应用锁（enableSecurity）占用了——
    /// 那其实是 Android 的 pattern_protection，键名当初抄错了位置。
    /// 沿用 Android 的键名会和应用锁串在一起（开隐私遮罩会顺带打开应用锁），
    /// 而改动 enableSecurity 的键又会把现有用户的应用锁设置清掉。
    /// 所以新设置换个键，旧的不动。
    public var enableSecureScreen: Bool {
        get { readPreference(\.enableSecureScreen) { _defaults.bool(forKey: Self.secureScreenKey) } }
        set { updatePreference(\.enableSecureScreen) { _defaults.set(newValue, forKey: Self.secureScreenKey) } }
    }

    // MARK: - 代理

    @ObservationIgnored
    public var appliedProxy: ProxySettings {
        // Older installations stored three independent fields. Until the
        // first explicit Apply, keep their previous effective configuration.
        if let saved = _defaults.dictionary(forKey: "applied_proxy") {
            return ProxySettings(mode: saved["mode"] as? Int ?? 0,
                                 host: saved["host"] as? String ?? "",
                                 port: saved["port"] as? Int ?? 0)
        }
        return ProxySettings(mode: _defaults.integer(forKey: "proxy_mode"),
                             host: _defaults.string(forKey: "proxy_host") ?? "",
                             port: _defaults.integer(forKey: "proxy_port"))
    }

    public func applyProxy(_ draft: ProxySettings) throws {
        let settings = try draft.validated()
        _defaults.set(["mode": settings.mode, "host": settings.host, "port": settings.port],
                      forKey: "applied_proxy")
    }

    // media_scan 与 apply_nav_bar_theme_color 两项已移除：
    //
    //   media_scan  控制是否往下载目录放 .nomedia，用来决定系统相册扫不扫描
    //               下载的图。iOS 没有 MediaScanner，也没有 .nomedia 这个约定，
    //               下载在 App 容器里本来就不会被相册扫到。
    //   apply_nav_bar_theme_color  给 Android 的系统导航栏（屏幕底部那条
    //               返回/主页栏）染主题色。iOS 没有这条栏，Home Indicator
    //               也不可染色。
    //
    // 两者都只是从 Android 抄过来的键，声明之后从没有任何代码读过。
    // 留着只会让人以为「这个功能有，只是还没接上」。

    init(defaults: UserDefaults = .standard) {
        _defaults = defaults
        // 注册默认值
        _defaults.register(defaults: [
            "gallery_site": EhSite.eHentai.rawValue,
            "domain_fronting": false,   // iOS URLSession 域名前置不可靠，默认禁用
            "built_in_hosts": false,    // iOS URLSession 域名前置不可靠，默认禁用
            "multi_thread_download": 3,
            "preload_image": 5,
            "download_order_asc": true,
            "download_list_pagination": true,
            "download_page_size": 50,
            "download_timeout": 0,      // Android DEFAULT_DOWNLOAD_TIMEOUT: no limit
            "read_cache_size": 320,
            // 新增默认值
            "show_tag_translations": true,
            "show_gallery_comment": true,
            "show_gallery_rating": true,
            "show_read_progress": true,
            "show_eh_events": true,
            "show_eh_limits": true,
            "default_categories": 0x3FF,
            "reading_direction": 1,    // RTL
            "page_scaling": 3,         // FIT
            "reading_fullscreen": true,
            "gallery_show_clock": true,
            "gallery_show_progress": true,
            "gallery_show_battery": true,
            "screen_lightness": 50,
            "recent_fav_cat": -1,
            "default_favorite_2": -2,
            "thumb_size": 1,
            "image_size": "auto",
            "history_info_size": 100,
            "show_live_activity": true,
        ])
    }
}

public enum ListMode: Int, Sendable, CaseIterable {
    // Match the persisted values the Settings picker has shown to users.
    case list = 0
    case compact = 1
    case grid = 2

    public var title: String {
        switch self {
        case .list: "列表"
        case .compact: "紧凑"
        case .grid: "网格"
        }
    }
}

/// 图片分辨率选项 (对应 Android EhConfig.IMAGE_SIZE_*)
public enum ImageResolution: String, Sendable, CaseIterable, Identifiable {
    case auto = "a"      // 自动
    case x780 = "780"    // 780px
    case x980 = "980"    // 980px
    case x1280 = "1280"  // 1280px
    case x1600 = "1600"  // 1600px
    case x2400 = "2400"  // 2400px

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "自动"
        case .x780: return "780x"
        case .x980: return "980x"
        case .x1280: return "1280x"
        case .x1600: return "1600x"
        case .x2400: return "2400x"
        }
    }
}

/// A task snapshots this value when it is admitted to the queue. Nil in a
/// legacy database record deliberately retains the previous resume behavior.
public enum DownloadQuality: String, CaseIterable, Identifiable, Sendable {
    case auto = "a"
    case x780 = "780"
    case x980 = "980"
    case x1280 = "1280"
    case x1600 = "1600"
    case x2400 = "2400"
    case original

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .auto: return "自动"
        case .original: return "原图优先"
        default: return "\(rawValue) px"
        }
    }

    public var siteResolution: String { self == .original ? Self.auto.rawValue : rawValue }

    /// Produce a task-session configuration, preserving unrelated keys and
    /// numeric fragments of other fields (e.g. xl_1-2-3).
    public func siteConfiguration(overriding value: String?) -> String {
        var entries = (value ?? "").split(separator: "-").map(String.init)
        entries.removeAll { $0.hasPrefix("xr_") || $0.hasPrefix("oi_") }
        // Original is selected from the explicit per-page link, never by
        // changing the server's normal-image response used as a fallback.
        return (entries + ["xr_\(siteResolution)", "oi_n"]).joined(separator: "-")
    }
}
