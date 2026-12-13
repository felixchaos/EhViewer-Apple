//
//  EhTheme.swift
//  ehviewer apple
//
//  Design system: colours.
//
//  The palette is Android EhViewer's (res/values/themes.xml, colors.xml;
//  docs/android-spec/theme.md). Android has three themes, light / dark / black,
//  and dark and black share the system's dark appearance, so a role cannot be
//  a two-way dynamic UIColor. Each role is a ShapeStyle that resolves against
//  the SwiftUI environment instead: the colour scheme picks light or dark, and
//  `ehAppearance` tells dark from black. Any change to either redraws every
//  view that uses a role, without rebuilding the view tree.
//

import SwiftUI
import EhSettings

#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// MARK: - Role

/// The Android theme a role resolves to.
nonisolated enum EhPalette: Sendable {
    case light, dark, black
}

/// One colour per Android theme, as 0xAARRGGBB.
nonisolated struct EhRole: ShapeStyle, View, Sendable {
    let light: UInt32
    let dark: UInt32
    let black: UInt32
    /// Applied on top of each value's own alpha.
    var alphaScale: Double = 1

    init(light: UInt32, dark: UInt32, black: UInt32) {
        self.light = light
        self.dark = dark
        self.black = black
    }

    /// The same colour in every theme.
    init(_ all: UInt32) {
        self.init(light: all, dark: all, black: all)
    }

    func resolve(in environment: EnvironmentValues) -> Color {
        color(environment.ehPalette)
    }

    /// For the few places that need a concrete Color or a platform colour
    /// (UIKit bridges); they must read the palette from the environment.
    func color(_ palette: EhPalette) -> Color {
        let (r, g, b, a) = components(palette)
        return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    #if canImport(UIKit)
    func uiColor(_ palette: EhPalette) -> UIColor {
        let (r, g, b, a) = components(palette)
        return UIColor(red: r, green: g, blue: b, alpha: a)
    }
    #endif

    /// Keeps the result a role (Color's own `opacity` returns Color too).
    func opacity(_ opacity: Double) -> EhRole {
        var role = self
        role.alphaScale *= opacity
        return role
    }

    @MainActor var body: some View { Rectangle().fill(self) }

    private func components(_ palette: EhPalette) -> (Double, Double, Double, Double) {
        let argb = switch palette {
        case .light: light
        case .dark: dark
        case .black: black
        }
        return (Double((argb >> 16) & 0xFF) / 255,
                Double((argb >> 8) & 0xFF) / 255,
                Double(argb & 0xFF) / 255,
                Double((argb >> 24) & 0xFF) / 255 * alphaScale)
    }
}

// MARK: - Palette

/// Android theme attributes (theme.md section 1-2), named after the attribute.
/// Values are light / dark / black.
nonisolated enum EhColor {

    // ── Window and chrome ─────────────────────────

    /// `android:windowBackground` (also `colorBackgroundFloating`: dialogs, popups, the drawer panel).
    static let windowBackground = EhRole(light: 0xFFFFFFFF, dark: 0xFF323232, black: 0xFF000000)
    /// `toolbarColor`: the Toolbar and the top-list spinner bar.
    static let toolbar = EhRole(light: 0xFF009688, dark: 0xFF323232, black: 0xFF000000)
    /// `ThemeOverlay.AppCompat.Dark.ActionBar`: toolbar title and icons are white in every theme.
    static let onToolbar = EhRole(0xFFFFFFFF)
    /// SettingsActivity's action bar (AppTheme.Settings, ActionBarStyle `?toolbarColor`): the
    /// dark theme draws it as MaterialComponents' #121212 surface, not the scenes' #323232.
    static let settingsToolbar = EhRole(light: 0xFF009688, dark: 0xFF121212, black: 0xFF000000)
    /// Its title is the theme's `textColorPrimary` (87 %): black over teal in the light theme.
    /// The back arrow stays white (`v_arrow_left_dark_x24`).
    static let onSettingsToolbarTitle = EhRole(light: 0xDE000000, dark: 0xDEFFFFFF, black: 0xDEFFFFFF)
    /// `colorPrimaryDark`, painted under the status bar (MainActivity.setStatusBarColor).
    static let statusBar = EhRole(light: 0xFF00796B, dark: 0xFF212121, black: 0xFF000000)

    // ── Theme colours ─────────────────────────────

    /// `colorPrimary`: dialog buttons, 下载 on the detail card (light), links.
    static let primary = EhRole(0xFF009688)
    /// `colorAccent` (= `colorControlActivated`): switches, checkboxes, sliders,
    /// selection marks, the generic widget tint.
    static let accent = EhRole(light: 0xFFE040FB, dark: 0xFF009688, black: 0xFF009688)
    /// `textColorThemePrimary`: 下载 text; white 70% in dark and black.
    static let textThemePrimary = EhRole(light: 0xFF009688, dark: 0xB3FFFFFF, black: 0xB3FFFFFF)
    /// `textColorThemeAccent`: 阅读 text, section links, download state text.
    static let textThemeAccent = EhRole(light: 0xFFE040FB, dark: 0xB3FFFFFF, black: 0xB3FFFFFF)
    /// `colorOnPrimary` (Material default white): text and icons on a primary or accent fill.
    static let onPrimary = EhRole(0xFFFFFFFF)

    // ── Content ───────────────────────────────────

    /// `contentColorPrimary`: cards, the SearchBar, the detail action card.
    static let card = EhRole(light: 0xFFF5F5F5, dark: 0xFF3A3A3A, black: 0xFF191919)
    /// `contentColorThemePrimary`: the gallery detail header band and the comment compose bar.
    static let contentThemePrimary = EhRole(light: 0xFF009688, dark: 0xFF3A3A3A, black: 0xFF000000)
    /// `contentColorReactive` activated: a checked card.
    static let cardActivated = EhRole(light: 0xFFE0E0E0, dark: 0xFF757575, black: 0xFF616161)
    /// `popupWindowStyle`: the list thumbnail's tag popup (list_thumb_popupwindow).
    static let popupWindow = EhRole(light: 0xFFF2F2F2, dark: 0xFF2E2E2E, black: 0xFF151515)
    /// `tile_background_activated`: the overlay on a checked grid tile.
    static let tileActivated = EhRole(0x7F9C27B0)
    /// `dividerColor` / `galleryDetailDivider`.
    static let divider = EhRole(light: 0x20000000, dark: 0x20FFFFFF, black: 0x20FFFFFF)
    /// `colorControlHighlight` (Material default): pressed and unselected
    /// control fills, image placeholders.
    static let controlHighlight = EhRole(light: 0x1F000000, dark: 0x33FFFFFF, black: 0x33FFFFFF)

    // ── Text ──────────────────────────────────────

    /// `android:textColorPrimary` (black overrides it with 85% white).
    static let textPrimary = EhRole(light: 0xDE000000, dark: 0xFFFFFFFF, black: 0xD9FFFFFF)
    /// `android:textColorSecondary`.
    static let textSecondary = EhRole(light: 0x8A000000, dark: 0xB3FFFFFF, black: 0xB3FFFFFF)
    /// `android:textColorTertiary` / hint.
    static let textTertiary = EhRole(light: 0x61000000, dark: 0x80FFFFFF, black: 0x80FFFFFF)

    // ── Icons ─────────────────────────────────────

    /// `drawableColorPrimary`: `v_*_x24` icons (SearchBar, list actions).
    static let drawablePrimary = EhRole(light: 0x8A000000, dark: 0xFFFFFFFF, black: 0xCCFFFFFF)
    /// `drawableColorSecondary`: disabled and unselected icons.
    static let drawableSecondary = EhRole(light: 0x42000000, dark: 0x4DFFFFFF, black: 0x3DFFFFFF)
    /// `drawableColorThemePrimary`: `v_*_primary_x48` action icons, the selected page.
    static let drawableThemePrimary = EhRole(light: 0xFF009688, dark: 0xFFFFFFFF, black: 0xCCFFFFFF)

    // ── Widgets ───────────────────────────────────

    /// `widgetColorThemePrimary`: the main FAB.
    static let fabMain = EhRole(light: 0xFF009688, dark: 0xFF616161, black: 0xFF323232)
    /// `widgetColorThemeAccent`: mini FABs, the fast-scroller handle, sliders.
    static let fabMini = EhRole(light: 0xFFE040FB, dark: 0xFF616161, black: 0xFF323232)
    /// AppCompat `switch_thumb_normal_material_light/dark`: an unchecked SwitchCompat thumb.
    static let switchThumbNormal = EhRole(light: 0xFFF1F1F1, dark: 0xFFBDBDBD, black: 0xFFBDBDBD)
    /// `iconColor`: FAB and `*_dark_x24` icon fill.
    static let fabIcon = EhRole(0xFFF5F5F5)
    /// `guideBackgroundColor`: the ShowcaseView coach mark.
    static let guideBackground = EhRole(light: 0xE5009688, dark: 0xE5303030, black: 0xE5000000)
    /// `progressColor`: the indeterminate ProgressView.
    static let progress = EhRole(light: 0xFFE040FB, dark: 0xFF757575, black: 0xFF616161)
    /// `tagBackgroundColor`: tag chips (white text).
    static let tagBackground = EhRole(light: 0xFF009688, dark: 0xFF4A4A4A, black: 0xFF292929)
    /// `tagGroupBackgroundColor`: namespace chips (white text).
    static let tagGroupBackground = EhRole(light: 0xFFE040FB, dark: 0xFF4A4A4A, black: 0xFF292929)
    /// `yellow_800`: SimpleRatingView and RatingBarTheme.
    static let ratingStar = EhRole(0xFFF9A825)
    /// Material Snackbar: inverse surface, so dark in light and light in dark.
    static let snackbar = EhRole(light: 0xFF323232, dark: 0xFFDCDCDC, black: 0xFFDCDCDC)
    static let onSnackbar = EhRole(light: 0xDEFFFFFF, dark: 0xDE000000, black: 0xDE000000)

    // ── Status (colors.xml constants, same in every theme) ─────

    /// `green_500`
    static let success = EhRole(0xFF4CAF50)
    /// `orange_500`
    static let warning = EhRole(0xFFFF9800)
    /// `red_500`, the app's error colour.
    static let danger = EhRole(0xFFF44336)
    /// `textColorThemePrimary2` / `loading_indicator_blue`.
    static let info = EhRole(0xFF1D87E4)
}

// MARK: - Theme setting

/// Apple backup values 0–3 stay unchanged; Android ordinals are different.
nonisolated enum EhAppTheme: Int, CaseIterable, Identifiable {
    case system = 0
    case light = 1
    case dark = 2
    case black = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "亮色"
        case .dark: "暗色"
        case .black: "黑色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark, .black: .dark
        }
    }

    func drawerSuccessor(visibleScheme: ColorScheme) -> Self {
        switch self {
        case .system: visibleScheme == .dark ? .black : .dark
        case .light: .dark
        case .dark: .black
        case .black: .light
        }
    }
}

private nonisolated struct EhAppearanceKey: EnvironmentKey {
    static let defaultValue = EhAppTheme.system
}

extension EnvironmentValues {
    var ehAppearance: EhAppTheme {
        get { self[EhAppearanceKey.self] }
        set { self[EhAppearanceKey.self] = newValue }
    }

    /// The colour scheme decides light or dark, so System follows the OS and a
    /// locally forced scheme wins; Black only replaces the dark palette.
    nonisolated var ehPalette: EhPalette {
        guard colorScheme == .dark else { return .light }
        return self[EhAppearanceKey.self] == .black ? .black : .dark
    }
}

private struct EhAppAppearanceModifier: ViewModifier {
    @AppStorage(AppSettings.themeKey) private var value = 0
    func body(content: Content) -> some View {
        let theme = EhAppTheme(rawValue: value) ?? .system
        content.environment(\.ehAppearance, theme)
            .preferredColorScheme(theme.colorScheme)
            // Generic widget tint is `colorAccent`; spinners use `progressColor`.
            .tint(tint)
            .progressViewStyle(EhProgressStyle())
    }

    private var tint: AnyShapeStyle? {
        #if os(iOS)
        switch EhTraitStormExperiment.shared.tint {
        case .role: AnyShapeStyle(EhColor.accent)
        case .plain: AnyShapeStyle(EhTraitStormExperiment.plainAccent)
        case .none: nil
        }
        #else
        AnyShapeStyle(EhColor.accent)
        #endif
    }
}

extension View {
    func ehAppAppearance() -> some View { modifier(EhAppAppearanceModifier()) }
}

/// Android tints a ProgressView (indeterminate) with `progressColor` and a
/// horizontal progress bar with `colorAccent`.
private struct EhProgressStyle: ProgressViewStyle {
    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if configuration.fractionCompleted == nil {
            ProgressView(configuration).tint(EhColor.progress)
        } else {
            ProgressView(configuration).tint(EhColor.accent)
        }
    }
}

// MARK: - Reader chrome

/// Reader controls always use light lettering against the dark reader chrome.
enum EhReaderChrome {
    static let label = Color.white.opacity(0.95)
    static let secondaryLabel = Color.white.opacity(0.65)
    static let tertiaryLabel = Color.white.opacity(0.42)
    static let fill = Color.white.opacity(0.14)
    /// AppTheme.Gallery is a dark theme: its `colorAccent` is teal.
    static let accent = EhColor.accent.color(.dark)
}

// Android lists sit flat on the window background in every theme.
extension View {
    func ehThemeListBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(EhColor.windowBackground.ignoresSafeArea())
    }

    /// A row of a plain List on the window colour: a clear cell lets the list's own
    /// background show (a cell otherwise paints the system background, black in dark),
    /// and the section's closing separator goes, as Android lists have no dividers.
    func ehPlainListRow() -> some View {
        listRowBackground(Color.clear)
            .listSectionSeparator(.hidden)
    }
}
