//
//  SettingsPrivacyPage.swift
//  ehviewer apple
//
//  Android PrivacyFragment (res/xml/privacy_settings.xml). 启用数据统计 and
//  关于数据统计 are not ported: the Apple app sends no analytics.
//

import SwiftUI
import EhSettings

struct SettingsPrivacyPage: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        // 图案保护 (SetSecurityActivity) is the app lock here: Face ID, Touch ID or the passcode.
        EhSwitchPreference(title: "启用应用锁",
                           summaryOn: "已设置应用锁", summaryOff: "未设置应用锁",
                           isOn: $settings.enableSecurity, identifier: "settings-app-lock")
        if settings.enableSecurity {
            EhListPreference(title: "解锁延迟",
                             entries: [("立即", 0), ("30 秒", 30), ("1 分钟", 60), ("5 分钟", 300), ("15 分钟", 900)],
                             selection: $settings.securityDelay, identifier: "settings-picker-security-delay")
                .ehPreferenceDivider()
        }
        // 不允许屏幕抓取 (`enable_secure`, FLAG_SECURE). iOS cannot block screenshots, only the
        // app switcher snapshot, so the row says what it does.
        EhSwitchPreference(title: "切到后台时隐藏内容", summary: "隐藏应用切换器中的内容预览，不阻止截屏。",
                           isOn: $settings.enableSecureScreen)
            .ehPreferenceDivider()
    }
}
