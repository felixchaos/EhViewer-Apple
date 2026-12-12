//
//  SettingsAboutPage.swift
//  ehviewer apple
//
//  Android AboutFragment (res/xml/about_settings.xml, 更新与支持), in its order.
//  The links point at this app's repository instead of the Android fork's.
//

import SwiftUI
import EhSettings

struct SettingsAboutPage: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.ehDialogs) private var dialogs
    @AppStorage(AppUpdateChecker.automaticCheckKey) private var automaticallyChecksForUpdates = true
    private var updateChecker: AppUpdateChecker { .shared }
    #if EH_OFFLINE_UI_FIXTURE && os(iOS) && targetEnvironment(simulator)
    @State private var fixtureUpdateAssetLinkCount = 0
    #endif

    private static let repository = "https://github.com/felixchaos/EhViewer-Apple"

    var body: some View {
        VStack(spacing: 0) { rows }
            .navigationDestination(isPresented: $showsReleaseNotes) {
                SettingsReleaseNotesView()
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar(.visible, for: .navigationBar)
                    #endif
                    .ehToolbarNavigationBar()
            }
    }

    @ViewBuilder
    private var rows: some View {
        Group {
            // `declaration`: a legal notice, not decoration — this is not an E-Hentai app.
            EhPreference(title: "EhViewer", summary: "EhViewer 与 E-Hentai.org 无任何联系")
            EhPreference(title: "作者", summary: "felixchaos") { openURL(URL(string: Self.repository)!) }
                .ehPreferenceDivider()
            // UrlPreference rows: the summary is the address they open.
            EhPreference(title: "最新版本", summary: Self.repository + "/releases") {
                openURL(URL(string: Self.repository + "/releases")!)
            }
            .ehPreferenceDivider()
            EhPreference(title: "问题帮助", summary: Self.repository + "/issues") {
                openURL(URL(string: Self.repository + "/issues")!)
            }
            .ehPreferenceDivider()
            EhPreferenceLink(title: "开源许可", summary: "EhViewer 的诞生离不开许多开源项目",
                             route: .licenses, identifier: "about-licenses")
                .ehPreferenceDivider()
            EhPreference(title: "版本号",
                         summary: "v\(updateChecker.currentVersion)（构建 \(updateChecker.currentBuild)）",
                         identifier: "about-version")
                .ehPreferenceDivider()
            // iOS: this version's release notes.
            EhPreferenceLink(title: "新特性", route: .whatsNew, identifier: "about-whats-new")
                .ehPreferenceDivider()
        }
        Group {
            EhPreference(title: "检查更新", summary: updateChecker.isChecking ? "正在检查更新…" : nil,
                         identifier: "about-check-for-updates", enabled: !updateChecker.isChecking) {
                Task {
                    await updateChecker.checkManually()
                    if let result = updateChecker.manualResult { show(result) }
                }
            }
            .ehPreferenceDivider()
            // 关闭自动更新: the inverse of the stored 启动时自动检查更新.
            EhSwitchPreference(title: "关闭自动更新",
                               isOn: Binding(get: { !automaticallyChecksForUpdates },
                                             set: { automaticallyChecksForUpdates = !$0 }),
                               identifier: "about-automatic-update-check")
                .ehPreferenceDivider()
            // 捐赠 is not ported: this app takes no donations.
            #if EH_OFFLINE_UI_FIXTURE && os(iOS) && targetEnvironment(simulator)
            if fixtureUpdateAssetLinkCount > 0 {
                Text("Fixture update asset links: \(fixtureUpdateAssetLinkCount)")
                    .padding()
            }
            #endif
        }
    }

    /// Android's update dialog for a found release; the other outcomes are toasts.
    private func show(_ result: AppUpdateChecker.ManualResult) {
        switch result {
        case .update(let info):
            let hint = info.minimumSystemVersionVerified
                ? AppUpdatePlatform.current.installationHint
                : "未能确认最低系统版本。安装前请核对发行说明。"
            dialogs?.present(EhMessageDialog(
                title: "发现新版本 v\(info.version)",
                message: hint,
                buttons: [
                    EhDialogButton("取消"),
                    EhDialogButton("查看发行说明", identifier: "about-release-notes") { openReleaseNotes() },
                    EhDialogButton("下载安装包", identifier: "about-download-update-asset") { download(info.downloadURL) },
                ]
            ))
        case .noNewerRelease:
            EhToast.info("未找到可提供的更高版本。")
        case .noCompatibleRelease:
            EhToast.info("未找到符合平台和已知系统要求的安装包。")
        case .unavailable:
            EhToast.failure("无法检查更新。请检查网络后重试。")
        }
    }

    @State private var showsReleaseNotes = false

    private func openReleaseNotes() { showsReleaseNotes = true }

    private func download(_ url: URL) {
        #if EH_OFFLINE_UI_FIXTURE && os(iOS) && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled,
           ProcessInfo.processInfo.environment["EH_FIXTURE_PUBLIC_UPDATES"] == "retry" {
            fixtureUpdateAssetLinkCount += 1
            return
        }
        #endif
        openURL(url)
    }
}

// MARK: - Pushed pages

/// 新特性: this build and the published notes of the same version.
struct SettingsWhatsNewView: View {
    private var updateChecker: AppUpdateChecker { .shared }

    var body: some View {
        EhPreferenceList {
            EhPreference(title: "当前构建",
                         summary: "v\(updateChecker.currentVersion)（构建 \(updateChecker.currentBuild)）")
            EhPreference(title: "功能简介",
                         summary: "在「下载」中长按已完成的画廊，可将 ZIP 文件隔空投送。\n可手动检查更新，或开启启动时自动检查。")
                .ehPreferenceDivider()
            Group {
                switch updateChecker.highlightsState {
                case .loading:
                    EhPreference(title: "发行说明", summary: "正在载入发行说明")
                case .published(let release):
                    SettingsReleaseNotesRows(notes: release.text, url: release.url)
                case .unpublished:
                    EhPreference(title: "发行说明", summary: "当前版本尚无公开发行说明。")
                case .unavailable:
                    EhPreference(title: "发行说明", summary: "无法载入发行说明。点按重试。") {
                        Task { await updateChecker.loadHighlights() }
                    }
                }
            }
            .ehPreferenceDivider()
            Text("说明来自同版本号的公开发行版，内部构建可能不同。")
                .font(.system(size: 12))
                .foregroundStyle(EhColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .ehPreferenceInset()
        }
        .navigationTitle("新特性")
        .task { await updateChecker.loadHighlights() }
    }
}

/// 发行说明 of the release the last manual check found.
struct SettingsReleaseNotesView: View {
    var body: some View {
        EhPreferenceList {
            if case .update(let info) = AppUpdateChecker.shared.manualResult {
                EhPreference(title: "v\(info.version)")
                SettingsReleaseNotesRows(notes: info.releaseNotes, url: info.releaseURL)
                    .ehPreferenceDivider()
            }
        }
        .navigationTitle("发行说明")
    }
}

/// Release notes as plain text, then the GitHub page.
private struct SettingsReleaseNotesRows: View {
    let notes: String?
    let url: URL
    @Environment(\.openURL) private var openURL

    var body: some View {
        Text(verbatim: notes.map(Self.plain) ?? "此版本未提供发行说明。")
            .font(.system(size: 14))
            .foregroundStyle(EhColor.textSecondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ehPreferenceInset()
        EhPreference(title: "在 GitHub 查看", summary: url.absoluteString) { openURL(url) }
            .ehPreferenceDivider()
    }

    /// Markdown headings and inline marks dropped; line breaks kept.
    nonisolated private static func plain(_ notes: String) -> String {
        notes.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let content = line.drop(while: { $0 == "#" })
            let text = String(content == line ? line : content.drop(while: { $0 == " " }))
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            return (try? AttributedString(markdown: text, options: options)).map { String($0.characters) } ?? text
        }.joined(separator: "\n")
    }
}

/// 开源许可: this project, its sources and the libraries it ships.
struct SettingsLicensesView: View {
    @State private var expanded: Set<String> = []

    var body: some View {
        EhPreferenceList {
            EhPreference(title: "EhViewer-Apple · Apache-2.0", summary: "Copyright © 2024 felixchaos")
            licenseText(Self.apache)
            EhPreference(title: "EhViewer", summary: "原始 Android EhViewer 项目")
                .ehPreferenceDivider()
            EhPreference(title: "EhViewer_CN_SXJ", summary: "EhViewer 中文分支，为本项目提供界面和功能参考。")
                .ehPreferenceDivider()
            ForEach(Self.libraries, id: \.name) { library in
                EhPreference(title: "\(library.name) · MIT",
                             summary: expanded.contains(library.name) ? nil : "点按查看许可文本") {
                    if expanded.contains(library.name) { expanded.remove(library.name) } else { expanded.insert(library.name) }
                }
                .ehPreferenceDivider()
                if expanded.contains(library.name) {
                    licenseText(library.copyright + "\n\n" + Self.mit)
                }
            }
        }
        .navigationTitle("开源许可")
    }

    private func licenseText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(EhColor.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .ehPreferenceInset(.horizontal)
            .ehPreferenceInset(.bottom)
    }

    private static let libraries: [(name: String, copyright: String)] = [
        ("GRDB.swift", "Copyright (C) 2015-2024 Gwendal Roué"),
        ("SwiftSoup", "Copyright (c) 2016 Nabil Chatbi"),
        ("SDWebImageSwiftUI", "Copyright (c) 2019 lizhuoli1126@126.com"),
    ]

    private static let apache = """
Licensed under the Apache License, Version 2.0 (the "License"); \
you may not use this file except in compliance with the License. \
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software \
distributed under the License is distributed on an "AS IS" BASIS, \
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied. \
See the License for the specific language governing permissions and \
limitations under the License.
"""

    private static let mit = """
Permission is hereby granted, free of charge, to any person obtaining a copy \
of this software and associated documentation files (the "Software"), to deal \
in the Software without restriction, including without limitation the rights \
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell \
copies of the Software, and to permit persons to whom the Software is \
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all \
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR \
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, \
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE \
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER \
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, \
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE \
SOFTWARE.
"""
}
