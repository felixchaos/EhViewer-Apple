//
//  SettingsView.swift
//  ehviewer apple
//
//  Android SettingsActivity (docs/android-spec/settings.md §1): a Toolbar over
//  the six-row headers list; each row opens one preference page in the same
//  screen, and Back returns to the list. Screens the pages open (hosts, filters,
//  my tags…) stand for Android's separate ToolbarActivity screens: they draw the
//  standard Toolbar (`ehToolbarActivity`), not the settings action bar.
//

import SwiftUI
import EhSettings

/// The six settings pages, named as the drawer's settings rows identify them.
enum SettingsPage: String, CaseIterable, Hashable {
    case eh, reading, downloads, privacy, advanced, about

    /// `settings_headers.xml` titles (zh-CN).
    var title: String {
        switch self {
        case .eh: "EH"
        case .reading: "阅读"
        case .downloads: "下载"
        case .privacy: "隐私"
        case .advanced: "高级"
        case .about: "更新与支持"
        }
    }

    /// The `*_primary_x24` drawable each header row shows.
    var icon: String {
        switch self {
        case .eh: "v_sad_panda_primary_x24"
        case .reading: "v_book_open_primary_x24"
        case .downloads: "v_download_primary_x24"
        case .privacy: "v_sec_primary_x24"
        case .advanced: "v_adb_primary_x24"
        case .about: "v_info_primary_x24"
        }
    }
}

/// Everything a settings screen can push.
enum SettingsRoute: Hashable {
    case page(SettingsPage)
    // Android activities and dialogs that are pages on iOS.
    case account, myTags, news, filter, blacklist, hosts, uconfig
    case defaultCategories, excludedNamespaces, excludedLanguages, favoriteNames
    case defaultDownloadQuality
    case licenses, whatsNew, releaseNotes
}

/// Settings, opened from the drawer's 设置 over the scene it covers.
struct SettingsView: View {
    /// Closes the whole screen (the toolbar's back arrow on the headers list).
    var onClose: (() -> Void)?
    /// Pushed on a stack that already exists (the More tab): no stack of its own.
    var isPushed = false
    @State private var path: [SettingsRoute] = []
    @Environment(\.dismiss) private var dismiss

    init(isPushed: Bool = false, onClose: (() -> Void)? = nil) {
        self.isPushed = isPushed
        self.onClose = onClose
    }

    var body: some View {
        if isPushed {
            SettingsHeaders(onClose: { dismiss() })
                .ehSettingsDestinations()
                .ehWindowOverlayHost()
        } else {
            stack
        }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            SettingsHeaders(onClose: onClose)
                .ehSettingsDestinations()
        }
        .ehWindowOverlayHost()
        .background(EhColor.windowBackground.ignoresSafeArea())
        #if os(iOS)
        .accessibilityAction(.escape) {
            if path.isEmpty { onClose?() } else { path.removeLast() }
        }
        #endif
    }
}

/// The first screen: six icon rows (`BasePreference`, 76 high, icon at 16, title at 72; on a
/// tablet 100 high, icon at 24, title at 80).
private struct SettingsHeaders: View {
    let onClose: (() -> Void)?
    @Environment(\.ehWindowMetrics) private var windowMetrics

    var body: some View {
        SettingsScreenFrame(title: "设置", backIdentifier: "drawer-settings-back", back: onClose) {
            EhPreferenceList {
                ForEach(Array(SettingsPage.allCases.enumerated()), id: \.element) { index, page in
                    NavigationLink(value: SettingsRoute.page(page)) {
                        HStack(spacing: 0) {
                            EhDrawableIcon(page.icon)
                                .foregroundStyle(EhColor.drawableThemePrimary)
                                .ehPreferenceInset(.leading)
                                .frame(width: windowMetrics.preferenceHeaderTitleInset, alignment: .leading)
                            // TextAppearance.AppCompat.Medium: 18, textColorPrimary.
                            Text(page.title)
                                .font(.system(size: 18))
                                .foregroundStyle(EhColor.textPrimary)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: windowMetrics.preferenceHeaderHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(EhPreferenceRowButtonStyle())
                    .accessibilityLabel(page.title)
                    .accessibilityIdentifier("drawer-settings-\(page.rawValue)")
                    .ehPreferenceDivider(index > 0)
                }
            }
        }
    }
}

/// One preference page with its Toolbar. Pushed in the settings screen, or in another
/// stack (the account page's shortcuts), where Back pops it the same way.
struct SettingsPageScreen: View {
    let page: SettingsPage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsScreenFrame(title: page.title, backIdentifier: "settings-back", back: { dismiss() }) {
            EhPreferenceList {
                switch page {
                case .eh: SettingsEhPage()
                case .reading: SettingsReadPage()
                case .downloads: SettingsDownloadPage()
                case .privacy: SettingsPrivacyPage()
                case .advanced: SettingsAdvancedPage()
                case .about: SettingsAboutPage()
                }
            }
        }
        .ehWindowOverlayHost()
    }
}

/// The colorPrimaryDark status bar strip, the Toolbar, then the page.
struct SettingsScreenFrame<Content: View>: View {
    let title: String
    var backIdentifier: String
    let back: (() -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            EhStatusBarStrip()
            #endif
            SettingsToolbar(title: title, backIdentifier: backIdentifier, back: back)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(EhColor.windowBackground.ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        // A pushed page goes Back on the leading-edge swipe too, as with its back arrow.
        .enableEdgeSwipeBack(true)
        #endif
    }
}

/// The settings action bar, drawn like the scenes' `EhPageHeader`: `actionBarSize` high on
/// `toolbarColor`, a white back arrow in a 56 pt button, the 20 pt title at 72 (80 from sw600dp).
private struct SettingsToolbar: View {
    let title: String
    let backIdentifier: String
    let back: (() -> Void)?
    @Environment(\.ehWindowMetrics) private var windowMetrics

    var body: some View {
        HStack(spacing: 0) {
            if let back {
                Button(action: back) {
                    EhDrawableIcon("v_arrow_left_dark_x24")
                        .foregroundStyle(EhColor.onToolbar)
                        .frame(width: EhWindowMetrics.toolbarNavigationWidth, height: windowMetrics.toolbarHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                .accessibilityIdentifier(backIdentifier)
            }
            Text(title)
                .font(.system(size: 20, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(EhColor.onSettingsToolbarTitle)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("settings-title")
                .padding(.leading, back == nil
                         ? windowMetrics.toolbarContentInset
                         : windowMetrics.toolbarContentInsetWithNavigation - EhWindowMetrics.toolbarNavigationWidth)
            Spacer(minLength: 16)
        }
        .frame(height: windowMetrics.toolbarHeight)
        // Not into the safe area: the status bar strip above paints colorPrimaryDark there.
        .background(EhColor.settingsToolbar, ignoresSafeAreaEdges: [])
        // The action bar's elevation shadow over the list.
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [.black.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 8)
                .offset(y: 8)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .zIndex(1)
    }
}

/// A row that opens another screen (`ActivityPreference`, or a page iOS adds).
struct EhPreferenceLink: View {
    let title: String
    var summary: String?
    let route: SettingsRoute
    var identifier: String?

    var body: some View {
        NavigationLink(value: route) {
            EhPreferenceText(title: title, summary: summary)
                .ehPreferenceInset(.horizontal)
                .padding(.vertical, EhPreferenceMetrics.verticalPadding)
                .frame(maxWidth: .infinity, minHeight: EhPreferenceMetrics.oneLineHeight, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(EhPreferenceRowButtonStyle())
        .accessibilityLabel(title)
        .accessibilityValue(summary ?? "")
        .accessibilityIdentifier(identifier ?? title)
    }
}

extension View {
    /// Registers the settings screens on the enclosing navigation stack.
    func ehSettingsDestinations() -> some View {
        navigationDestination(for: SettingsRoute.self) { route in
            SettingsDestination(route: route)
        }
    }
}

struct SettingsDestination: View {
    let route: SettingsRoute

    var body: some View {
        switch route {
        case .page(let page):
            SettingsPageScreen(page: page)
        case .account: ProfileView().ehToolbarActivity()
        case .myTags: MyTagsView().ehToolbarActivity()
        case .news: EhNewsView().ehToolbarActivity()
        case .filter: FilterView().ehToolbarActivity()
        case .blacklist: SettingsBlacklistView().ehToolbarActivity()
        case .hosts: HostsView().ehToolbarActivity()
        case .uconfig: UConfigView().ehToolbarActivity()
        case .defaultCategories: SettingsDefaultCategoriesView().ehToolbarActivity()
        case .excludedNamespaces: SettingsExcludedNamespacesView().ehToolbarActivity()
        case .excludedLanguages: SettingsExcludedLanguagesView().ehToolbarActivity()
        case .favoriteNames: SettingsFavoriteNamesView().ehToolbarActivity()
        case .defaultDownloadQuality: DefaultDownloadQualityView().ehToolbarActivity()
        case .licenses: SettingsLicensesView().ehToolbarActivity()
        case .whatsNew: SettingsWhatsNewView().ehToolbarActivity()
        case .releaseNotes: SettingsReleaseNotesView().ehToolbarActivity()
        }
    }
}
