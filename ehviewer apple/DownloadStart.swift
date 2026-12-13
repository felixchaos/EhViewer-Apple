import SwiftUI
import EhModels
import EhSettings
import EhDatabase
import EhDownload

/// A download asked for by a scene: the galleries, and what to do once they are queued.
@MainActor
struct DownloadStartRequest {
    let galleries: [GalleryInfo]
    var didSubmit: (@MainActor () async -> Void)? = nil
}

/// Starts downloads for the scenes of a workspace (the shell owns the label dialog). Equal for
/// the layer's lifetime: it carries the layer's one actions object.
struct DownloadStartNavigation: Sendable, Equatable {
    let actions: WorkspaceSceneActions

    @MainActor
    func callAsFunction(_ request: DownloadStartRequest) { actions.startDownload(request) }

    static func == (lhs: DownloadStartNavigation, rhs: DownloadStartNavigation) -> Bool {
        lhs.actions === rhs.actions
    }
}

private struct DownloadStartNavigationKey: EnvironmentKey {
    static let defaultValue: DownloadStartNavigation? = nil
}

extension EnvironmentValues {
    var ehDownloadStart: DownloadStartNavigation? {
        get { self[DownloadStartNavigationKey.self] }
        set { self[DownloadStartNavigationKey.self] = newValue }
    }
}

/// CommonOperations.startDownload, the one flow every 下载 goes through (list, detail,
/// History, Favorites). Galleries already in the download list just start again; new ones
/// start at once under the default download label (下载标签 remembered, or no labels at all)
/// and otherwise after the label dialog. Each start reports 已添加至下载列表 or why not.
@MainActor
enum DownloadStartFlow {
    /// Returns the request when the label dialog has to ask; nil once the downloads started.
    static func start(_ request: DownloadStartRequest) async -> DownloadStartRequest? {
        let plan = await GalleryActionService.shared.planDownloadPlacement(for: request.galleries)
        if plan.asksForGroup { return request }
        await commit(request, placement: plan.placement)
        return nil
    }

    static func commit(_ request: DownloadStartRequest, placement: DownloadManager.StartPlacement) async {
        await GalleryActionService.shared.download(request.galleries, placement: placement)
        await request.didSubmit?()
    }
}

/// startDownload's ListCheckBoxDialogBuilder: titled 下载, 默认 then every download label, and
/// 记住下载标签 under them. Checked, the label becomes the default and later downloads skip the
/// dialog; unchecked, the default is cleared. A tap outside cancels and starts nothing.
struct DownloadLabelDialog: View {
    let request: DownloadStartRequest
    let close: () -> Void
    @State private var remember = false
    private var catalog: DownloadLabelCatalog { .shared }

    var body: some View {
        let records = catalog.records
        EhListDialog(
            title: "下载",
            items: ["默认"] + records.map(\.label),
            identifier: "download-label-dialog",
            checkBox: EhListDialogCheckBox(title: "记住下载标签", isOn: $remember,
                                           identifier: "download-label-remember"),
            onSelect: { index in
                let record = index > 0 && index <= records.count ? records[index - 1] : nil
                catalog.setDefault(remember ? (record.map { .named($0.label) } ?? .ungrouped) : .ask)
                let request = request
                close()
                Task { @MainActor in
                    await DownloadStartFlow.commit(request, placement: record?.id.map(DownloadManager.StartPlacement.group) ?? .ungrouped)
                }
            },
            onCancel: close)
    }
}

struct DefaultDownloadQualityView: View {
    @State private var selection = AppSettings.shared.defaultDownloadQuality

    /// A preference screen of single-choice rows (the ListPreference dialog's radio rows, as a
    /// page): the note, then one row per quality with its radio button at the end.
    var body: some View {
        EhPreferenceList {
            Text("用于新下载。单次选择不会修改默认值。")
                .font(.system(size: 14))
                .foregroundStyle(EhColor.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .ehPreferenceInset()
            DownloadQualityChoices(selection: selection) {
                selection = $0
                AppSettings.shared.defaultDownloadQuality = $0
            }
        }
        .ehPushedPageHeader("默认下载清晰度")
    }
}

private struct DownloadQualityChoices: View {
    let selection: DownloadQuality
    let choose: (DownloadQuality) -> Void

    var body: some View {
        ForEach(DownloadQuality.allCases) { quality in
            let selected = quality == selection
            Button { choose(quality) } label: {
                HStack(spacing: 16) {
                    EhPreferenceText(title: quality.title, summary: detail(for: quality))
                    EhRadioMark(isOn: selected)
                }
                .ehPreferenceInset(.horizontal)
                .padding(.vertical, EhPreferenceMetrics.verticalPadding)
                .frame(maxWidth: .infinity, minHeight: EhPreferenceMetrics.oneLineHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(EhPreferenceRowButtonStyle())
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("download-quality-\(quality.rawValue)")
            .ehPreferenceDivider()
        }
    }

    private func detail(for quality: DownloadQuality) -> String? {
        switch quality {
        case .auto: return "使用站点自动分辨率"
        case .original: return "无原图链接时使用自动"
        default: return nil
        }
    }
}
