import EhDatabase
import EhSettings
import SwiftUI
import UniformTypeIdentifiers

/// Separate from the existing Apple settings JSON import.
struct AndroidLibraryImportControl: View {
    @State private var showsFilePicker = false
    @State private var isWorking = false
    @State private var preview: Preview?
    @State private var showsOutcome = false
    @State private var outcomeTitle = ""
    @State private var outcomeBody = ""

    private struct Preview: Identifiable, Sendable {
        let id = UUID()
        let source: AndroidLibraryImport
        let summary: AndroidLibraryImportSummary
        let historyLimit: Int
    }

    var body: some View {
        // Android's 导入数据 row (advanced_settings.xml); it reads that app's exported database.
        EhPreference(title: "导入数据",
                     summary: isWorking ? "请稍候" : "从安卓 EhViewer 导出的数据导入本地收藏与阅读历史",
                     identifier: "settings-android-library-import", enabled: !isWorking) {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if let fixture = EhOfflineUIFixture.injectedImportURL {
                preparePreview(fixture)
                return
            }
            #endif
            showsFilePicker = true
        }
        // Some file providers mark SQLite exports as generic data. Validate
        // inside the importer rather than relying on extension/UTI alone.
        .fileImporter(isPresented: $showsFilePicker, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): preparePreview(url)
            case .failure: showFailure(.cannotRead)
            }
        }
        // The confirmation step is an AlertDialog over the settings page, as Android confirms
        // its imports, not a sheet with a navigation bar.
        .ehWindowOverlay(isPresented: preview != nil) {
            if let candidate = preview { previewDialog(candidate) }
        }
        .ehWindowOverlay(isPresented: showsOutcome) {
            EhMessageDialog(title: outcomeTitle, message: outcomeBody,
                            identifier: "android-import-outcome-dialog",
                            buttons: [EhDialogButton("好", identifier: "android-import-outcome-ok") {
                                showsOutcome = false
                                outcomeTitle = ""
                            }],
                            onCancel: {
                                showsOutcome = false
                                outcomeTitle = ""
                            })
        }
    }

    private func previewDialog(_ candidate: Preview) -> some View {
        EhAlertDialog(title: "导入安卓资料", identifier: "android-import-preview-dialog",
                      buttons: [
                          EhDialogButton("取消", identifier: "android-import-cancel", isEnabled: !isWorking) {
                              preview = nil
                          },
                          EhDialogButton("导入", identifier: "android-import-confirm",
                                         isEnabled: !isWorking && candidate.summary.importableCount > 0,
                                         dismisses: false) {
                              apply(candidate)
                          },
                      ],
                      cancelable: !isWorking,
                      onCancel: { preview = nil }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("仅导入安卓本地收藏和阅读历史。不覆盖已有记录，不导入书签、下载文件或账号资料。")
                    Text("导入预览")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(EhColor.textSecondary)
                        .accessibilityAddTraits(.isHeader)
                    Text("本地收藏：\(Self.describe(candidate.summary.favorites))")
                        .accessibilityIdentifier("android-import-preview-favorites")
                    Text("阅读历史：\(Self.describe(candidate.summary.history))")
                        .accessibilityIdentifier("android-import-preview-history")
                    if candidate.summary.history.overHistoryLimit > 0 {
                        Text("\(candidate.summary.history.overHistoryLimit) 条记录超出上限（\(candidate.historyLimit) 条），本次跳过。可在高级设置调整上限。")
                            .foregroundStyle(EhColor.textSecondary)
                    }
                    Text("导入不清除已有历史。之后新增记录仍受上限限制。")
                        .foregroundStyle(EhColor.textSecondary)
                }
                .font(.system(size: EhDialogMetrics.messageSize))
                .foregroundStyle(EhColor.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, EhDialogMetrics.padding)
                .padding(.bottom, 8)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private static func describe(_ counts: AndroidLibraryImportCounts) -> String {
        "新增 \(counts.new) · 已存在 \(counts.existing) · 无效 \(counts.invalid)"
    }

    private func preparePreview(_ url: URL) {
        guard !isWorking else { return }
        isWorking = true
        outcomeTitle = ""
        let historyLimit = AppSettings.shared.historyInfoSize
        Task { @MainActor in
            defer { isWorking = false }
            do {
                let (source, summary) = try await Task.detached(priority: .userInitiated) {
                    guard url.startAccessingSecurityScopedResource() else {
                        throw AndroidLibraryImportError.cannotRead
                    }
                    defer { url.stopAccessingSecurityScopedResource() }
                    let source = try AndroidLibraryImport(exportAt: url)
                    let summary = try EhDatabase.shared.previewAndroidLibrary(source, historyLimit: historyLimit)
                    return (source, summary)
                }.value
                preview = Preview(source: source, summary: summary, historyLimit: historyLimit)
            } catch {
                showFailure((error as? AndroidLibraryImportError) ?? .destinationUnavailable)
            }
        }
    }

    private func apply(_ candidate: Preview) {
        guard !isWorking else { return }
        isWorking = true
        let historyLimit = AppSettings.shared.historyInfoSize
        Task { @MainActor in
            defer {
                isWorking = false
                preview = nil
                if !outcomeTitle.isEmpty { showsOutcome = true }
            }
            do {
                let summary = try await Task.detached(priority: .userInitiated) {
                    try EhDatabase.shared.importAndroidLibrary(candidate.source, historyLimit: historyLimit)
                }.value
                outcomeTitle = summary.importableCount > 0 ? "导入数据成功" : "无新增记录"
                outcomeBody = "本地收藏：\(Self.describe(summary.favorites))\n阅读历史：\(Self.describe(summary.history))"
                if summary.history.overHistoryLimit > 0 {
                    outcomeBody += "\n另有 \(summary.history.overHistoryLimit) 条历史超出上限，未导入。"
                }
            } catch {
                outcomeTitle = "未能导入"
                outcomeBody = AndroidLibraryImportError.destinationUnavailable.localizedDescription
            }
        }
    }

    private func showFailure(_ error: AndroidLibraryImportError) {
        outcomeTitle = "未能导入"
        outcomeBody = error.localizedDescription
        showsOutcome = true
    }
}
