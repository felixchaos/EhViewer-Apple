//
//  ReaderMenuDialog.swift
//  ehviewer apple
//
//  Android GalleryActivity's "菜单" dialog (dialog_gallery_menu.xml,
//  docs/android-spec/reader.md G): an AlertDialog with the fifteen rows in Android's order,
//  applied only on 确定. Tapping outside discards the changes. The reader theme is dark, so
//  the dialog is #323232 (#000000 in Black) whatever the app's theme is.
//

#if os(iOS)
import SwiftUI
import EhSettings

/// The dialog's values until 确定.
struct ReaderMenuDraft: Equatable {
    var screenRotation: ReaderScreenRotation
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
        screenRotation = settings.readerScreenRotation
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
        settings.readerScreenRotation = screenRotation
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

struct ReaderMenuDialog: View {
    let direction: ReadingDirection
    let onApply: (ReaderMenuDraft) -> Void
    let onDismiss: () -> Void

    @State private var draft: ReaderMenuDraft?

    var body: some View {
        EhAlertDialog(title: "菜单", identifier: "reader-menu",
                      buttons: [EhDialogButton("确定", identifier: "reader-menu-ok") {
                          if let draft { onApply(draft) }
                      }],
                      onCancel: onDismiss) {
            if let binding = Binding($draft) {
                ReaderIndicatingScrollView { rows(binding) }
            }
        }
        .onAppear {
            if draft == nil { draft = ReaderMenuDraft(settings: .shared, direction: direction) }
        }
    }

    /// The LinearLayout: `keyline_margin` padding, a transparent `spacer_keyline` (16dp)
    /// between rows.
    private func rows(_ draft: Binding<ReaderMenuDraft>) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            picker("屏幕方向", id: "screen-rotation", selection: draft.screenRotation,
                   options: ReaderScreenRotation.allCases.map { ($0, $0.label) })
            picker("阅读方向", id: "direction", selection: draft.readingDirection,
                   options: ReadingDirection.allCases.map { ($0, $0.label) })
            picker("页面缩放", id: "page-scaling", selection: draft.scaleMode,
                   options: ScaleMode.allCases.map { ($0, $0.label) })
            picker("开页位置", id: "start-position", selection: draft.startPosition,
                   options: StartPosition.allCases.map { ($0, $0.label) })
            ReaderWeightedRow(weights: [1, 2]) {
                Text("自动翻页(秒)")
                    .font(.system(size: 14))
                    .frame(maxWidth: .infinity, alignment: .leading)
                // SeekBar max 15, no value label.
                EhSeekBar(range: AppSettings.autoPageIntervalRange, value: draft.autoPageInterval, tint: .reader,
                          accessibilityLabel: "自动翻页(秒)",
                          accessibilityValue: "\(draft.wrappedValue.autoPageInterval) 秒")
                    .frame(height: Self.seekBarHeight)
                    .accessibilityIdentifier("reader-menu-auto-page-interval")
            }
            toggle("屏幕常亮", id: "keep-screen-on", isOn: draft.keepScreenOn)
            toggle("显示时钟", id: "show-clock", isOn: draft.showClock)
            toggle("显示进度", id: "show-progress", isOn: draft.showProgress)
            toggle("显示电量", id: "show-battery", isOn: draft.showBattery)
            toggle("显示页面间隔", id: "page-interval", isOn: draft.showPageInterval)
            toggle("使用音量键翻页", id: "volume-page", isOn: draft.volumePage)
            // The sub-switch's LinearLayout stays when the switch is GONE, so its dividers
            // still leave 16dp more (shot 13); with the switch it is weights 2 : 20 : 1, 12sp.
            if draft.wrappedValue.volumePage {
                ReaderWeightedRow(weights: [2, 20, 1]) {
                    Color.clear.frame(width: 0, height: 0)
                    toggle("反转音量键翻页方向", id: "reverse-volume", isOn: draft.reverseVolumePage, size: 12)
                    Color.clear.frame(width: 0, height: 0)
                }
            } else {
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
            toggle("全屏", id: "fullscreen", isOn: draft.fullscreen)
            toggle("自定义屏幕亮度", id: "custom-lightness", isOn: draft.customLightness)
            EhSeekBar(range: AppSettings.screenLightnessRange, value: draft.lightness,
                      isEnabled: draft.wrappedValue.customLightness, tint: .reader,
                      accessibilityLabel: "屏幕亮度")
                .frame(height: Self.seekBarHeight)
                .accessibilityIdentifier("reader-menu-lightness")
        }
        .foregroundStyle(EhColor.textPrimary)
        .padding(16)
    }

    /// A SeekBar's own height (wrap_content): about 22dp; the control keeps its touch band.
    private static let seekBarHeight: CGFloat = 22

    /// A SwitchCompat row (48dp at least, 14sp text): the whole row toggles, the switch at its end.
    private func toggle(_ title: String, id: String, isOn: Binding<Bool>, size: CGFloat = 14) -> some View {
        Button { isOn.wrappedValue.toggle() } label: {
            HStack(spacing: 16) {
                Text(title)
                    .font(.system(size: size))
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

    /// The 14sp title and its CuteSpinner (16sp, wrap_content height), one third to two thirds
    /// (layout_weight 1 and 2).
    private func picker<Value: Hashable>(_ title: String, id: String, selection: Binding<Value>,
                                         options: [(Value, String)]) -> some View {
        ReaderWeightedRow(weights: [1, 2]) {
            Text(title)
                .font(.system(size: 14))
                .frame(maxWidth: .infinity, alignment: .leading)
            EhSpinner(options: options.map { (value: $0.0, title: $0.1) }, selection: selection,
                      identifier: "reader-menu-\(id)", color: EhColor.textPrimary,
                      fillsWidth: true, minHeight: 24)
        }
    }
}

/// A horizontal LinearLayout whose children have `layout_width="0dp"` and these weights:
/// each gets its share of the width, the row is as tall as the tallest, children centred.
private struct ReaderWeightedRow: Layout {
    let weights: [CGFloat]

    init(weights: [CGFloat]) { self.weights = weights }

    private func widths(_ total: CGFloat, count: Int) -> [CGFloat] {
        let used = Array(weights.prefix(count)) + Array(repeating: 0, count: max(0, count - weights.count))
        let sum = max(used.reduce(0, +), 1)
        return used.map { total * $0 / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let shares = widths(width, count: subviews.count)
        let height = zip(subviews, shares).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, share) in zip(subviews, widths(bounds.width, count: subviews.count)) {
            let size = subview.sizeThatFits(.init(width: share, height: nil))
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                          proposal: .init(width: share, height: size.height))
            x += share
        }
    }
}

/// com.hippo.widget.IndicatingScrollView: as tall as its content up to the room the dialog
/// has, with a 1dp `dividerColor` line at the top while the content is scrolled down, and at
/// the bottom while more is below (shots 13, 13g).
private struct ReaderIndicatingScrollView<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var contentFrame: CGRect = .zero
    @State private var viewport: CGFloat = 0

    var body: some View {
        ScrollView {
            content()
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onAppear { contentFrame = proxy.frame(in: .named(Self.space)) }
                            .onChange(of: proxy.frame(in: .named(Self.space))) { _, frame in contentFrame = frame }
                    }
                }
        }
        .coordinateSpace(name: Self.space)
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: contentFrame.height > 0 ? contentFrame.height : nil)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { viewport = $0 }
        .overlay(alignment: .top) {
            if contentFrame.minY < -0.5 { indicator }
        }
        .overlay(alignment: .bottom) {
            if contentFrame.maxY > viewport + 0.5 { indicator }
        }
    }

    private static var space: String { "reader-menu-scroll" }

    private var indicator: some View {
        Rectangle().fill(EhColor.divider).frame(height: 1).accessibilityHidden(true)
    }
}
#endif
