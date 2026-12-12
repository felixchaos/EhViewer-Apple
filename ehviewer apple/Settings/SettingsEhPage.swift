//
//  SettingsEhPage.swift
//  ehviewer apple
//
//  Android EhFragment (res/xml/eh_settings.xml), in its order. Rows iOS adds
//  are marked "iOS" and sit next to the Android row they belong with.
//

import SwiftUI
import EhSettings
import EhModels
#if os(iOS)
import UIKit
#else
import AppKit
#endif

struct SettingsEhPage: View {
    @Bindable private var settings = AppSettings.shared
    @State private var vm = SettingsViewModel()
    @State private var showsLogin = false
    @Environment(\.ehPreferenceDialogs) private var dialogs
    @Environment(\.openURL) private var openURL
    @AppStorage(AppSettings.detailCoverSizeKey) private var detailCoverSize = 0
    #if os(iOS)
    @AppStorage(AppSettings.detailCardWidthKey) private var detailCardWidth = 0
    #endif
    private var profile: AccountProfileStore { .shared }

    var body: some View {
        // One stack, so the modifiers below attach once rather than to every row.
        VStack(spacing: 0) {
            account
            site
            theme
            list
            thumbnails
            tags
            filters
            gallery
            favorites
        }
        .onAppear { profile.synchronize() }
        .sheet(isPresented: $showsLogin) { LoginView() }
        .onChange(of: profile.memberID) { _, memberID in
            if memberID != nil { showsLogin = false }
        }
    }

    // MARK: 退出登录, 身份 Cookie

    @ViewBuilder
    private var account: some View {
        if profile.isSignedIn {
            EhPreference(title: "退出登录", summary: "退出登录后重启应用以便再次登录",
                         identifier: "settings-sign-out") {
                dialogs?.present(AnyView(EhMessageDialog(
                    message: "天哪，我的老伙计，你要退出登录吗？我是说，你真的要退出登录吗？",
                    buttons: [EhDialogButton("是的，我是说，真的") {
                        Task {
                            await vm.logout()
                            EhToast.info("已退出登录")
                        }
                    }]
                )))
            }
        } else {
            // iOS: a guest signs in here (Android restarts into its sign-in screen instead).
            EhPreference(title: "登录", identifier: "settings-sign-in") { showsLogin = true }
        }
        EhPreference(title: "身份 Cookie", summary: "可用于登录") { showIdentityCookies() }
            .ehPreferenceDivider()
    }

    /// IdentityCookiePreference: the three cookies and 复制, or 未登录.
    private func showIdentityCookies() {
        let cookies = ["https://e-hentai.org", "https://exhentai.org"].flatMap {
            HTTPCookieStorage.shared.cookies(for: URL(string: $0)!) ?? []
        }
        func value(_ name: String) -> String {
            cookies.first { $0.name == name }?.value ?? "null"
        }
        let names = ["ipb_member_id", "ipb_pass_hash", "igneous"]
        guard names.contains(where: { name in cookies.contains { $0.name == name } }) else {
            dialogs?.present(AnyView(EhMessageDialog(title: "身份 Cookie", message: "未登录",
                                                     buttons: [EhDialogButton("确定")])))
            return
        }
        let text = names.map { "\($0): \(value($0))" }.joined(separator: "\n")
        dialogs?.present(AnyView(EhMessageDialog(
            title: "身份 Cookie",
            message: "身份 Cookie 可用于登录该账号。\n注意数据安全\n\n" + text,
            buttons: [EhDialogButton("复制") {
                #if os(iOS)
                UIPasteboard.general.string = text
                #else
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                #endif
                EhToast.info("已复制到剪切板")
            }]
        )))
    }

    // MARK: 画廊站点, EHentai 设置, 我的标签

    @ViewBuilder
    private var site: some View {
        EhListPreference(
            title: "画廊站点",
            entries: [("e-hentai", EhSite.eHentai), ("exhentai", EhSite.exHentai)],
            selection: Binding(
                get: { GallerySiteSession.requestedSite },
                set: { site in
                    if !GallerySiteSession.selectInApp(site) { EhToast.failure("登录后可使用 ExHentai。") }
                }
            ),
            identifier: "settings-default-site"
        )
        .ehPreferenceDivider()
        EhPreference(title: "EHentai 设置", summary: "EHentai 网站上的设置") {
            let host = GallerySiteSession.effectiveSite == .exHentai ? "exhentai.org" : "e-hentai.org"
            openURL(URL(string: "https://\(host)/uconfig.php")!)
        }
        .ehPreferenceDivider()
        EhPreferenceLink(title: "我的标签", summary: "EHentai 网站上的我的标签", route: .myTags)
            .ehPreferenceDivider()
        // iOS: Android's GetProfileScene and NewsScene are reached from here.
        EhPreferenceLink(title: "账号资料与配额", route: .account)
            .ehPreferenceDivider()
        EhPreferenceLink(title: "站内公告", route: .news)
            .ehPreferenceDivider()
    }

    // MARK: 主题, 深色跟随系统, 系统主题

    /// Android's three themes; 深色跟随系统 is Apple's 跟随系统 value (light or dark, never black).
    @ViewBuilder
    private var theme: some View {
        let followsSystem = settings.theme == EhAppTheme.system.rawValue
        let systemDark = Self.systemIsDark
        EhListPreference(
            title: "主题",
            entries: [("亮色", EhAppTheme.light), ("暗色", EhAppTheme.dark), ("黑色", EhAppTheme.black)],
            selection: Binding(
                get: {
                    let theme = EhAppTheme(rawValue: settings.theme) ?? .system
                    return theme == .system ? (systemDark ? .dark : .light) : theme
                },
                set: { settings.theme = $0.rawValue }
            ),
            identifier: "settings-picker-theme"
        )
        .ehPreferenceDivider()
        EhSwitchPreference(
            title: "深色跟随系统",
            isOn: Binding(
                get: { followsSystem },
                set: { follow in
                    settings.theme = (follow ? EhAppTheme.system : (systemDark ? .dark : .light)).rawValue
                }
            ),
            identifier: "settings-theme-auto-switch"
        )
        .ehPreferenceDivider()
        // 导航栏应用主题配色 is not ported: iOS has no navigation bar to tint, and Android never reads it.
        EhPreference(title: "系统主题", summary: systemDark ? "深色" : "浅色")
    }

    private static var systemIsDark: Bool {
        #if os(iOS)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.screen.traitCollection.userInterfaceStyle == .dark
        #else
        return NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        #endif
    }

    // MARK: 启动页, 列表模式, 显示阅读进度, 详情大小

    @ViewBuilder
    private var list: some View {
        // Android offers 主页, 订阅, 热门. The iOS shell cannot start on 订阅; it adds
        // 排行榜, 收藏, 下载 and 历史 (`MainTab.fromLaunchPage`).
        EhListPreference(
            title: "启动页",
            entries: [("主页", 0), ("热门", 1), ("排行榜", 2), ("收藏", 3), ("下载", 4), ("历史", 5)],
            selection: $settings.launchPage,
            identifier: "settings-picker-launch-page"
        )
        .ehPreferenceDivider()
        // 详情 and 缩略图 are Android's; 紧凑 is the iOS-only dense list.
        EhListPreference(
            title: "列表模式",
            entries: [("详情", ListMode.list), ("缩略图", ListMode.grid), ("紧凑", ListMode.compact)],
            selection: $settings.listMode,
            identifier: "settings-picker-gallery-list-mode"
        )
        .ehPreferenceDivider()
        EhSwitchPreference(title: "显示阅读进度", summary: "在详情列表模式下显示每个画廊的阅读进度",
                           isOn: $settings.showReadProgress)
            .ehPreferenceDivider()
        #if os(iOS)
        EhListPreference(title: "详情大小", entries: [("长", 0), ("短", 1)],
                         selection: $detailCardWidth, identifier: "settings-picker-detail-card-width")
            .ehPreferenceDivider()
        #endif
        // iOS: the cover size of the gallery detail page.
        EhListPreference(title: "详情页封面", entries: [("常规", 0), ("大号", 1)],
                         selection: $detailCoverSize, identifier: "settings-picker-detail-cover-size")
            .ehPreferenceDivider()
    }

    // MARK: 缩略图大小, 历史记录数量, 缩略图分辨率, 修正缩略图链接 …

    @ViewBuilder
    private var thumbnails: some View {
        EhListPreference(title: "缩略图大小", entries: [("大", 2), ("中", 1), ("小", 0)],
                         selection: $settings.thumbSize, identifier: "settings-picker-thumbnail-size")
            .ehPreferenceDivider()
        let sizes = Array(Set([100, 500, 1000, 5000, 10000, 20000, settings.historyInfoSize])).sorted()
        EhListPreference(title: "历史记录数量", entries: sizes.map { ("\($0)", $0) },
                         selection: $settings.historyInfoSize, identifier: "settings-picker-history-size")
            .ehPreferenceDivider()
        // Apple keeps its two values (the uconfig preview size) instead of 自动 / 250x / 300x.
        EhListPreference(
            title: "缩略图分辨率",
            entries: [("普通", 0), ("高清", 1)],
            selection: Binding(get: { settings.thumbResolution },
                               set: { settings.thumbResolution = $0; EhConfigSync.apply() }),
            summary: { "\($0)，指定分辨率可能使获取缩略图失败" },
            identifier: "settings-picker-thumb-resolution"
        )
        .ehPreferenceDivider()
        EhSwitchPreference(title: "修正缩略图链接", isOn: $settings.fixThumbUrl)
            .ehPreferenceDivider()
        EhSwitchPreference(title: "显示日文标题", summary: "需同时在 EHentai 网站设置中启用 Japanese Title",
                           isOn: $settings.showJpnTitle)
            .ehPreferenceDivider()
        EhSwitchPreference(title: "显示画廊页数", summary: "在画廊列表中显示页数", isOn: $settings.showGalleryPages)
            .ehPreferenceDivider()
    }

    // MARK: 显示标签翻译, 补充翻译

    @ViewBuilder
    private var tags: some View {
        EhSwitchPreference(title: "显示标签翻译",
                           summary: "显示翻译后的标签而非原始文字（需花费时间来下载数据文件）",
                           isOn: $settings.showTagTranslations)
            .ehPreferenceDivider()
        if settings.showTagTranslations {
            // iOS: the database state and a manual update.
            EhPreference(title: "更新标签翻译数据库", summary: vm.tagDbStatus,
                         identifier: "settings-tag-database", enabled: !vm.isUpdatingTagDb) {
                Task { await vm.updateTagDatabase() }
            }
            .ehPreferenceDivider()
            // UrlPreference: the summary is the URL. iOS translates with EhTagTranslation's data.
            let source = "https://github.com/EhTagTranslation/Database"
            EhPreference(title: "补充翻译（由 EhTagTranslator 提供）", summary: source) {
                openURL(URL(string: source)!)
            }
            .ehPreferenceDivider()
        }
    }

    // MARK: 屏蔽画廊 and the uconfig search filters

    @ViewBuilder
    private var filters: some View {
        EhPreferenceLink(title: "屏蔽画廊", summary: "根据标题、上传者、标签屏蔽画廊", route: .filter,
                         identifier: "settings-filter")
            .ehPreferenceDivider()
        // iOS: the account's uconfig filters, under Android's own strings for them.
        EhPreferenceLink(title: "主页分类显示", summary: "默认在主页所显示的分类", route: .defaultCategories)
            .ehPreferenceDivider()
        EhPreferenceLink(title: "排除标签组", summary: "在默认搜索中排除指定标签组", route: .excludedNamespaces)
            .ehPreferenceDivider()
        EhPreferenceLink(title: "排除语言", summary: "在主页与搜索中隐藏指定语言的画廊", route: .excludedLanguages)
            .ehPreferenceDivider()
    }

    // MARK: 显示画廊评论 … 移动网络警告

    @ViewBuilder
    private var gallery: some View {
        EhSwitchPreference(title: "显示画廊评论", isOn: $settings.showGalleryComment)
            .ehPreferenceDivider()
        EhSwitchPreference(title: "显示画廊评分", isOn: $settings.showGalleryRating)
            .ehPreferenceDivider()
        // 评论黑名单 (BlackListActivity) has no iOS counterpart yet.
        EhSwitchPreference(title: "显示E站事件", isOn: $settings.showEhEvents)
            .ehPreferenceDivider()
        EhSwitchPreference(title: "显示E站配额", isOn: $settings.showEhLimits)
            .ehPreferenceDivider()
        EhSwitchPreference(title: "移动网络警告", isOn: $settings.cellularNetworkWarning)
            .ehPreferenceDivider()
    }

    // MARK: iOS: favourites

    @ViewBuilder
    private var favorites: some View {
        let slots = [("每次询问", -2), ("本地收藏", -1)] + (0..<10).map { (settings.favCatName($0), $0) }
        EhListPreference(title: "默认收藏夹", entries: slots, selection: $settings.defaultFavSlot,
                         identifier: "settings-picker-default-favorite")
            .ehPreferenceDivider()
        EhPreferenceLink(title: "收藏夹名称", route: .favoriteNames)
            .ehPreferenceDivider()
    }
}
