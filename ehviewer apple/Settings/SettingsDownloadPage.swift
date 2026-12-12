//
//  SettingsDownloadPage.swift
//  ehviewer apple
//
//  Android DownloadFragment (res/xml/download_settings.xml), in its order.
//

import SwiftUI
import EhSettings
import EhDownload

struct SettingsDownloadPage: View {
    @Bindable private var settings = AppSettings.shared
    @State private var vm = SettingsViewModel()
    @Environment(\.ehDialogs) private var dialogs

    var body: some View {
        Group {
            location
            // 允许媒体扫描 is not ported: no iOS gallery app scans the app's folder.
            EhListPreference(
                title: "下载线程数",
                entries: Array(Set([1, 3, 5, 7, settings.multiThreadDownload])).sorted().map { ("\($0)", $0) },
                selection: $settings.multiThreadDownload,
                summary: { "最多同时下载 \($0) 张图片" },
                identifier: "settings-picker-download-thread"
            )
            .ehPreferenceDivider()
            preload
            EhSwitchPreference(title: "列表分页", summary: "在列表长度大于500时分页功能才会生效",
                               isOn: $settings.downloadListPagination, identifier: "settings-download-pagination")
                .ehPreferenceDivider()
            resolution
            timeout
            EhSwitchPreference(title: "正序下载", summary: "下载全部画廊时正序下载",
                               isOn: $settings.downloadOrderAscending, identifier: "settings-download-order")
                .ehPreferenceDivider()
            EhSwitchPreference(title: "观看时同步下载", summary: "在浏览未下载画廊时，自动将浏览到的图片保存到下载目录",
                               isOn: $settings.syncDownloadWhileReading, identifier: "settings-sync-download")
                .ehPreferenceDivider()
        }
        Group {
            appleExtras
            maintenance
        }
        #if EH_OFFLINE_UI_FIXTURE && os(iOS) && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled,
           ProcessInfo.processInfo.environment["EH_FIXTURE_RESTORE_DOWNLOAD_SETTINGS"] == "1" {
            Button("恢复测试下载设置") {
                _ = try? SettingsBackup.restoreAppJSON(Data(#"{"download_timeout":30,"preload_image":3}"#.utf8))
            }
            .buttonStyle(.bordered)
            .padding()
            .accessibilityIdentifier("fixture-restore-download-settings")
        }
        #endif
    }

    /// 下载路径: Android lets the user pick a folder; the iOS folder is the app's own.
    @ViewBuilder
    private var location: some View {
        #if os(macOS)
        EhPreference(title: "下载路径", summary: vm.downloadPath) { vm.chooseDownloadPath() }
        #else
        // Shown inside the app's container (`~` is the container, not the user's home).
        EhPreference(title: "下载路径",
                     summary: (AppDownloadRuntime.manager.downloadDirectory.path as NSString).abbreviatingWithTildeInPath,
                     identifier: "settings-download-location")
        #endif
    }

    /// 预载图片: Android's choices, capped by what this device can hold in memory.
    @ViewBuilder
    private var preload: some View {
        let limit = ReaderViewModel.platformPreloadBudget
        let effective = ReaderPreloadPolicy.effectiveCount(requested: settings.preloadImage, deviceLimit: limit)
        EhListPreference(
            title: "预载图片",
            entries: ReaderPreloadPolicy.choices(requested: settings.preloadImage, deviceLimit: limit)
                .map { ("\($0)", $0) },
            selection: $settings.preloadImage,
            summary: { _ in
                effective < settings.preloadImage
                    ? "向后预载 \(effective) 张图片（本机上限 \(limit) 张）"
                    : "向后预载 \(effective) 张图片"
            },
            identifier: "settings-picker-preload-pages"
        )
        .ehPreferenceDivider()
    }

    /// 图片分辨率 (`image_size`) and 下载原图. iOS adds 默认下载清晰度, which new downloads
    /// use; 下载原图 is its 原图优先 choice.
    @ViewBuilder
    private var resolution: some View {
        let known: [ImageResolution] = [.auto, .x780, .x1280, .x1600, .x2400]
        let resolutions = known.contains(settings.imageResolution) ? known : known + [settings.imageResolution]
        EhListPreference(
            title: "图片分辨率",
            entries: resolutions.map { ($0.displayName, $0) },
            selection: Binding(get: { settings.imageResolution },
                               set: { settings.imageResolution = $0; EhConfigSync.apply() }),
            summary: { "\($0)，大于 1280x 的分辨率可能不好使" },
            identifier: "settings-picker-image-resolution"
        )
        .ehPreferenceDivider()
        EhSwitchPreference(
            title: "下载原图", summary: "这很危险！勾选此项会导致下载配额与GP迅速流失",
            isOn: Binding(
                get: { settings.defaultDownloadQuality == .original },
                set: { original in
                    settings.defaultDownloadQuality = original
                        ? .original : DownloadQuality(rawValue: settings.imageResolution.rawValue) ?? .auto
                }
            ),
            identifier: "settings-download-origin-image"
        )
        .ehPreferenceDivider()
        EhPreferenceLink(title: "默认下载清晰度", summary: settings.defaultDownloadQuality.title,
                         route: .defaultDownloadQuality, identifier: "download-default-quality-entry")
            .ehPreferenceDivider()
    }

    /// 下载超时时间: Android's entries; an older Apple value (60) stays listed.
    @ViewBuilder
    private var timeout: some View {
        EhListPreference(
            title: "下载超时时间",
            entries: AppSettings.downloadTimeoutChoices(current: settings.downloadTimeout)
                .filter { $0 != 60 || settings.downloadTimeout == 60 }
                .map { ($0 == 0 ? "无上限" : "\($0)", $0) },
            selection: $settings.downloadTimeout,
            summary: { "\($0) 秒，下载一张图片的最大可用时长。" },
            identifier: "settings-picker-download-timeout"
        )
        .ehPreferenceDivider()
    }

    /// iOS-only download rows.
    @ViewBuilder
    private var appleExtras: some View {
        let delays = Array(Set(stride(from: 0, through: 2000, by: 250).map { $0 } + [settings.downloadDelay])).sorted()
        EhListPreference(title: "下载延迟", entries: delays.map { ("\($0) ms", $0) },
                         selection: $settings.downloadDelay, summary: { "每张图片下载前等待 \($0)" },
                         identifier: "settings-picker-download-delay")
            .ehPreferenceDivider()
        #if os(iOS)
        EhSwitchPreference(title: "灵动岛显示下载进度",
                           isOn: Binding(get: { settings.showLiveActivity },
                                         set: { DownloadNotificationBridge.setLiveActivityEnabled($0) }),
                           identifier: "settings-live-activity")
            .ehPreferenceDivider()
        #endif
    }

    /// 恢复下载项 and 清理下载冗余 (TaskPreference: a progress dialog, then a toast), and
    /// 清空无效的下载项 (a confirmation, a progress dialog, then a toast).
    @ViewBuilder
    private var maintenance: some View {
        EhPreference(title: "恢复下载项", summary: "恢复下载目录里的所有下载项",
                     identifier: "settings-restore-downloads", enabled: !vm.isRestoring && !vm.isCleaning) {
            Task {
                dialogs?.present(EhProgressDialog())
                await vm.restoreDownloadItems()
                dialogs?.dismiss()
            }
        }
        .ehPreferenceDivider()
        EhPreference(title: "清理下载冗余", summary: "清理下载目录中不在下载列表里的图片文件",
                     identifier: "settings-clean-redundancy", enabled: !vm.isRestoring && !vm.isCleaning) {
            Task {
                dialogs?.present(EhProgressDialog())
                let preview = await vm.previewRedundancy()
                dialogs?.dismiss()
                guard let preview else { return }
                // Android deletes at once; iOS confirms what it found first.
                dialogs?.present(EhMessageDialog(
                    title: "清理下载冗余",
                    message: SettingsViewModel.cleanupConfirmation(preview)
                        + "\n仅删除本次检查列入范围的未登记下载目录，包括此前保留的文件。此操作无法撤销。",
                    buttons: [
                        EhDialogButton("取消"),
                        EhDialogButton("删除") {
                            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                            EhOfflineUIFixture.stageDownloadAfterMaintenancePreview()
                            #endif
                            Task { await vm.confirmCleanRedundancy(preview) }
                        },
                    ]
                ))
            }
        }
        .ehPreferenceDivider()
        EhPreference(title: "清空无效的下载项",
                     summary: "清空任何无效的下载项，尤其是下载未完整的下载项，不会清空已完成的下载项",
                     identifier: "settings-clean-invalid-downloads", enabled: !vm.isRestoring && !vm.isCleaning) {
            dialogs?.present(EhMessageDialog(
                title: "清空无效的下载项",
                message: "确定清空无效的下载项？",
                identifier: "settings-clean-invalid-confirm",
                buttons: [
                    EhDialogButton("取消"),
                    EhDialogButton("确定", identifier: "settings-clean-invalid-ok") {
                        Task {
                            dialogs?.present(EhProgressDialog(title: "正在清理下载项"))
                            await vm.cleanInvalidDownloads()
                            dialogs?.dismiss()
                        }
                    },
                ]
            ))
        }
        .ehPreferenceDivider()
    }
}
