//
//  ReaderMenuDialog.swift
//  ehviewer apple
//
//  Android GalleryActivity's "菜单" dialog (dialog_gallery_menu.xml,
//  docs/android-spec/reader.md G): fifteen rows in Android's order, applied only on 确定.
//  Tapping outside discards the changes.
//

#if os(iOS)
import SwiftUI
import EhSettings

/// The dialog's values until 确定.
struct ReaderMenuDraft: Equatable {
    var screenRotation: Int
    var readingDirection: ReadingDirection
    var scaleMode: ScaleMode
    var startPosition: StartPosition
    var autoPageInterval: Int
    var keepScreenOn: Bool
    var showClock: Bool
    var showProgress: Bool
    var showBattery: Bool
    var showPageInterval: Bool
    var volumePage: Bool
    var reverseVolumePage: Bool
    var fullscreen: Bool
    var customLightness: Bool
    var lightness: Int

    @MainActor init(settings: AppSettings, direction: ReadingDirection) {
        screenRotation = settings.screenRotation
        readingDirection = direction
        scaleMode = settings.readerScaleMode
        startPosition = settings.readerStartPosition
        autoPageInterval = settings.autoPageInterval
        keepScreenOn = settings.keepScreenOn
        showClock = settings.showClock
        showProgress = settings.showProgress
        showBattery = settings.showBattery
        showPageInterval = settings.showPageInterval
        volumePage = settings.volumePage
        reverseVolumePage = settings.reverseVolumePage
        fullscreen = settings.readingFullscreen
        customLightness = settings.customScreenLightness
        lightness = settings.screenLightness
    }

    /// Writes only what changed, so reopening and confirming never rewrites a backup.
    @MainActor func apply(to settings: AppSettings) {
        if settings.screenRotation != screenRotation { settings.screenRotation = screenRotation }
        settings.readerScaleMode = scaleMode
        settings.readerStartPosition = startPosition
        if settings.autoPageInterval != autoPageInterval { settings.autoPageInterval = autoPageInterval }
        if settings.keepScreenOn != keepScreenOn { settings.keepScreenOn = keepScreenOn }
        if settings.showClock != showClock { settings.showClock = showClock }
        if settings.showProgress != showProgress { settings.showProgress = showProgress }
        if settings.showBattery != showBattery { settings.showBattery = showBattery }
        if settings.showPageInterval != showPageInterval { settings.showPageInterval = showPageInterval }
        if settings.volumePage != volumePage { settings.volumePage = volumePage }
        if settings.reverseVolumePage != reverseVolumePage { settings.reverseVolumePage = reverseVolumePage }
        if settings.readingFullscreen != fullscreen { settings.readingFullscreen = fullscreen }
        if settings.customScreenLightness != customLightness { settings.customScreenLightness = customLightness }
        if settings.screenLightness != lightness { settings.screenLightness = lightness }
    }
}

/// 屏幕方向 entries. Android's fourth, 自动旋转, forces the sensor over the system
/// rotation lock, which iOS does not allow an app to do.
enum ReaderScreenRotation: Int, CaseIterable {
    case system = 0, portrait = 1, landscape = 2

    var label: String {
        switch self {
        case .system: "系统默认"
        case .portrait: "竖屏"
        case .landscape: "横屏"
        }
    }
}

struct ReaderMenuDialog: View {
    let isBlackTheme: Bool
    let direction: ReadingDirection
    let onApply: (ReaderMenuDraft) -> Void
    let onDismiss: () -> Void

    @State private var draft: ReaderMenuDraft?

    var body: some View {
        ZStack {
            Color.black.opacity(0.6)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
                .accessibilityLabel("关闭菜单")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("reader-menu-scrim")
            if let binding = Binding($draft) {
                card(binding)
            }
        }
        .onAppear {
            if draft == nil { draft = ReaderMenuDraft(settings: .shared, direction: direction) }
        }
    }

    private var cardColor: Color {
        isBlackTheme ? Color(white: 0x21 / 255) : Color(white: 0x42 / 255)
    }

    private func card(_ draft: Binding<ReaderMenuDraft>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("菜单")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 12)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    picker("屏幕方向", id: "screen-rotation",
                           selection: draft.screenRotation, options: ReaderScreenRotation.allCases.map { ($0.rawValue, $0.label) })
                    divider
                    picker("阅读方向", id: "direction",
                           selection: draft.readingDirection, options: ReadingDirection.allCases.map { ($0, $0.label) })
                    divider
                    picker("页面缩放", id: "page-scaling",
                           selection: draft.scaleMode, options: ScaleMode.allCases.map { ($0, $0.label) })
                    divider
                    picker("开页位置", id: "start-position",
                           selection: draft.startPosition, options: StartPosition.allCases.map { ($0, $0.label) })
                    divider
                    VStack(alignment: .leading, spacing: 4) {
                        Text("自动翻页(秒)")
                        EhSeekBar(range: 0...15, value: draft.autoPageInterval, tint: .reader,
                                  accessibilityLabel: "自动翻页(秒)",
                                  accessibilityValue: "\(draft.wrappedValue.autoPageInterval) 秒")
                            .accessibilityIdentifier("reader-menu-auto-page-interval")
                    }
                    .padding(.vertical, 8)
                    divider
                    toggle("屏幕常亮", id: "keep-screen-on", isOn: draft.keepScreenOn)
                    divider
                    toggle("显示时钟", id: "show-clock", isOn: draft.showClock)
                    divider
                    toggle("显示进度", id: "show-progress", isOn: draft.showProgress)
                    divider
                    toggle("显示电量", id: "show-battery", isOn: draft.showBattery)
                    divider
                    toggle("显示页面间隔", id: "page-interval", isOn: draft.showPageInterval)
                    divider
                    toggle("使用音量键翻页", id: "volume-page", isOn: draft.volumePage)
                    if draft.wrappedValue.volumePage {
                        toggle("反转音量键翻页方向", id: "reverse-volume", isOn: draft.reverseVolumePage)
                            .font(.system(size: 12))
                            .padding(.leading, 16)
                    }
                    divider
                    toggle("全屏", id: "fullscreen", isOn: draft.fullscreen)
                    divider
                    toggle("自定义屏幕亮度", id: "custom-lightness", isOn: draft.customLightness)
                    EhSeekBar(range: 0...200, value: draft.lightness,
                              isEnabled: draft.wrappedValue.customLightness, tint: .reader,
                              accessibilityLabel: "屏幕亮度")
                        .opacity(draft.wrappedValue.customLightness ? 1 : 0.38)
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("reader-menu-lightness")
                }
                .font(.system(size: 16))
                .foregroundStyle(.white)
                .tint(Color(ReaderPalette.ring))
                .padding(.horizontal, 24)
            }
            HStack {
                Spacer()
                Button("确定") { onApply(draft.wrappedValue) }
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color(ReaderPalette.ring))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("reader-menu-ok")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
        }
        .frame(maxWidth: 400)
        .frame(maxHeight: 560)
        .background(RoundedRectangle(cornerRadius: 4).fill(cardColor))
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
        // The card's own frame, without the margin around it, which belongs to the scrim.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reader-menu")
        .padding(.horizontal, 24)
        .padding(.vertical, 40)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
    }

    /// A SwitchCompat row: the whole row toggles, the switch at its end.
    private func toggle(_ title: String, id: String, isOn: Binding<Bool>) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            HStack(spacing: 16) {
                Text(title)
                    .frame(maxWidth: .infinity, alignment: .leading)
                EhAndroidSwitch(isOn: isOn.wrappedValue)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // One switch element for VoiceOver and UI tests, labelled by the title.
        .accessibilityRepresentation {
            Toggle(isOn: isOn) { Text(title) }
                .toggleStyle(.switch)
        }
        .accessibilityIdentifier("reader-menu-\(id)")
    }

    /// The title and its CuteSpinner, one third to two thirds (layout_weight 1 and 2).
    private func picker<Value: Hashable>(_ title: String, id: String, selection: Binding<Value>,
                                         options: [(Value, String)]) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                Text(title)
                    .frame(width: geometry.size.width / 3, alignment: .leading)
                EhSpinner(options: options.map { (value: $0.0, title: $0.1) }, selection: selection,
                          identifier: "reader-menu-\(id)", color: EhRole(0xFFFFFFFF))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: geometry.size.height)
        }
        .frame(height: 48)
    }
}
#endif
