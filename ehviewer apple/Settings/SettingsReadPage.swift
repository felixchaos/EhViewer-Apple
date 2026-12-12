//
//  SettingsReadPage.swift
//  ehviewer apple
//
//  Android ReadFragment (res/xml/read_settings.xml), in its order.
//

import SwiftUI
import EhSettings

struct SettingsReadPage: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        Group {
            // 屏幕方向 turns only the reader (ScreenRotationSceneBridge); the entries are the
            // reader menu's (ReaderScreenRotation).
            EhListPreference(title: "屏幕方向",
                             entries: ReaderScreenRotation.allCases.map { ($0.label, $0) },
                             selection: $settings.readerScreenRotation, identifier: "settings-picker-screen-rotation")
            // 刷新率 is not ported: iOS picks the display rate itself (Android drops the row
            // where ReadingRefreshRate is unsupported).
            EhListPreference(title: "阅读方向",
                             entries: ReadingDirection.allCases.map { ($0.label, $0) },
                             selection: Binding(get: { ReadingDirection.preferred }, set: { $0.saveAsDefault() }),
                             identifier: "settings-picker-reading-direction")
                .ehPreferenceDivider()
            EhListPreference(title: "页面缩放", entries: ScaleMode.allCases.map { ($0.label, $0) },
                             selection: $settings.readerScaleMode, identifier: "settings-picker-page-scaling")
                .ehPreferenceDivider()
            EhListPreference(title: "开页位置", entries: StartPosition.allCases.map { ($0.label, $0) },
                             selection: $settings.readerStartPosition, identifier: "settings-picker-start-position")
                .ehPreferenceDivider()
            let interval = AppSettings.autoPageSliderRange
            EhSeekBarPreference(title: "自动翻页(秒)", range: interval,
                                value: Binding(get: { min(settings.autoPageInterval, interval.upperBound) },
                                               set: { settings.autoPageInterval = $0 }),
                                identifier: "settings-auto-page-interval",
                                accessibilityValue: { "\($0) 秒" })
                .ehPreferenceDivider()
        }
        Group {
            EhSwitchPreference(title: "屏幕常亮", isOn: $settings.keepScreenOn)
                .ehPreferenceDivider()
            EhSwitchPreference(title: "显示时钟", isOn: $settings.showClock)
                .ehPreferenceDivider()
            EhSwitchPreference(title: "显示进度", isOn: $settings.showProgress)
                .ehPreferenceDivider()
            EhSwitchPreference(title: "显示电量", isOn: $settings.showBattery)
                .ehPreferenceDivider()
            EhSwitchPreference(title: "显示页面间隔", isOn: $settings.showPageInterval)
                .ehPreferenceDivider()
            EhSwitchPreference(title: "使用音量键翻页", isOn: $settings.volumePage)
                .ehPreferenceDivider()
            // Not tied to 使用音量键翻页 by a dependency, as in read_settings.xml.
            EhSwitchPreference(title: "反转音量键翻页方向", isOn: $settings.reverseVolumePage)
                .ehPreferenceDivider()
            EhSwitchPreference(title: "全屏", isOn: $settings.readingFullscreen)
                .ehPreferenceDivider()
            EhSwitchPreference(title: "自定义屏幕亮度", isOn: $settings.customScreenLightness,
                               identifier: "settings-custom-lightness")
                .ehPreferenceDivider()
            // `android:dependency="custom_screen_lightness"`: disabled, not hidden. 0–200, as the reader menu.
            EhSeekBarPreference(title: "屏幕亮度", range: AppSettings.screenLightnessRange,
                                value: $settings.screenLightness,
                                identifier: "settings-reading-brightness",
                                accessibilityValue: { "\($0)%" },
                                enabled: settings.customScreenLightness)
                .ehPreferenceDivider()
        }
        colorFilter
    }

    /// iOS: the reader's colour filter (Android's reader menu has it, not its settings).
    @ViewBuilder
    private var colorFilter: some View {
        EhSwitchPreference(title: "色彩滤镜 (护眼)", isOn: $settings.colorFilter)
            .ehPreferenceDivider()
        if settings.colorFilter {
            let presets = [("轻", 0x14000000), ("中", 0x20000000), ("强", 0x40000000)]
            let current = settings.colorFilterColor
            let custom = presets.contains { $0.1 == current } ? [] :
                [("自定（\(((current >> 24) & 0xff) * 100 / 255)%）", current)]
            EhListPreference(title: "滤镜强度", entries: presets + custom, selection: $settings.colorFilterColor,
                             identifier: "settings-reading-filter-strength")
                .ehPreferenceDivider()
        }
    }
}
