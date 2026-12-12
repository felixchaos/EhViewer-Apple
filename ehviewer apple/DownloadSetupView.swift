import SwiftUI
import EhModels
import EhSettings
import EhDatabase
import EhDownload

@MainActor
struct DownloadSetupRequest {
    let galleries: [GalleryInfo]
    var didSubmit: (@MainActor () async -> Void)? = nil

}

struct DownloadSetupNavigation: Sendable {
    let open: @MainActor @Sendable (DownloadSetupRequest) -> Void

    @MainActor
    func callAsFunction(_ request: DownloadSetupRequest) { open(request) }
}

private struct DownloadSetupNavigationKey: EnvironmentKey {
    static let defaultValue: DownloadSetupNavigation? = nil
}

extension EnvironmentValues {
    var ehDownloadSetupNavigation: DownloadSetupNavigation? {
        get { self[DownloadSetupNavigationKey.self] }
        set { self[DownloadSetupNavigationKey.self] = newValue }
    }
}

/// A full window page. It lives above the retained source workspace and
/// dismisses back to that same selection/scroll state, without modal alerts.
struct DownloadSetupView: View {
    let request: DownloadSetupRequest
    let close: () -> Void
    @Environment(\.ehWindowMetrics) private var windowMetrics
    @State private var quality = AppSettings.shared.defaultDownloadQuality
    @State private var plan: GalleryActionService.DownloadPlacementPlan?
    @State private var labelID: Int64?
    private var catalog: DownloadLabelCatalog { .shared }
    private var label: String? {
        guard let labelID else { return nil }
        return catalog.records.first(where: { $0.id == labelID })?.label
    }
    @State private var rememberLabel = false
    @State private var requiresConsent = DownloadNetworkPrompt.requiresConfirmation
    @State private var submitted = false
    @State private var retainedConflicts: [GalleryInfo] = []
    @State private var submission: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button(action: close) {
                    Label("返回", systemImage: "chevron.backward")
                        .labelStyle(.iconOnly)
                        .font(.headline)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("download-setup-back")
                Text("下载设置")
                    .font(.system(size: 20, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .padding(.horizontal, 12)
            // The Android Toolbar: white on `toolbarColor`.
            .foregroundStyle(EhColor.onToolbar)
            .frame(minHeight: windowMetrics.toolbarHeight)
            .background(EhColor.toolbar)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    summary
                    if requiresConsent { networkWarning }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("本次清晰度").font(.headline).accessibilityAddTraits(.isHeader)
                        DownloadQualityChoices(selection: quality) {
                            quality = $0
                            retainedConflicts = []
                        }
                        .disabled(submitted)
                    }
                    if plan?.asksForGroup == true { labelChoices }
                    Text("已有下载任务沿用原清晰度。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: 560)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            Divider()
            if !retainedConflicts.isEmpty { retainedWarning }
            HStack(spacing: 10) {
                Text(quality.title)
                    .foregroundStyle(.secondary)
                    .font(.subheadline.monospacedDigit())
                Spacer()
                Button(action: submit) {
                    Label(requiresConsent ? "继续下载" : "加入下载队列", systemImage: "arrow.down.circle.fill")
                        .font(.headline)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(submitted || plan == nil)
                .accessibilityIdentifier("download-setup-submit")
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(EhColor.windowBackground.ignoresSafeArea())
        .task {
            plan = await GalleryActionService.shared.planDownloadPlacement(for: request.galleries)
        }
        .onDisappear { submission?.cancel() }
    }

    private var retainedWarning: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("本地图片已保留。可在下载设置中恢复原任务。", systemImage: "exclamationmark.triangle")
                .foregroundStyle(EhColor.warning)
                .accessibilityIdentifier("download-setup-retained-conflict")
            if request.galleries.count > 1 {
                Text("未提交本次下载。以下项目的本地图片与所选清晰度不匹配，或清晰度无法确认。")
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(retainedConflicts, id: \.gid) { gallery in
                            Text(gallery.bestTitle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .accessibilityIdentifier("download-setup-conflict-\(gallery.gid)")
                        }
                    }
                }
                .frame(maxHeight: retainedConflicts.count == 1 ? 45 : 92)
            }
        }
        .font(.footnote)
        .frame(maxWidth: 520, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }

    private var summary: some View {
        HStack(spacing: 14) {
            Image(systemName: request.galleries.count == 1 ? "arrow.down.to.line" : "tray.full")
                .font(.title2.weight(.semibold))
                .foregroundStyle(EhColor.primary)
                .frame(width: 54, height: 54)
                .background(EhColor.primary.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(request.galleries.count == 1
                     ? request.galleries[0].bestTitle
                     : "\(request.galleries.count) 项下载")
                    .font(.headline)
                    .lineLimit(3)
                if let gallery = request.galleries.first, request.galleries.count == 1, gallery.pages > 0 {
                    Text("\(gallery.pages) 页").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .ehCard()
    }

    private var networkWarning: some View {
        Label("当前使用蜂窝网络或受限网络。", systemImage: "exclamationmark.triangle")
            .font(.subheadline)
            .foregroundStyle(EhColor.warning)
            .accessibilityIdentifier("download-setup-network-warning")
    }

    private var labelChoices: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("下载分类").font(.headline).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                labelRow("未分类", value: nil)
                ForEach(catalog.records, id: \.id) { record in
                    Divider().padding(.leading, 14)
                    labelRow(record.label, value: record.id)
                }
            }
            .ehCard()
            Toggle("记住下载分类", isOn: $rememberLabel)
                .font(.subheadline)
        }
    }

    private func labelRow(_ title: String, value: Int64?) -> some View {
        let selected = (label == nil ? nil : labelID) == value
        return Button {
            labelID = value
        } label: {
            HStack {
                Text(title).foregroundStyle(EhColor.textPrimary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(EhColor.accent)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func submit() {
        guard let plan, !submitted else { return }
        // A switch to a metered network while this page is open must not
        // silently enqueue on the first tap.
        if !requiresConsent && DownloadNetworkPrompt.requiresConfirmation {
            requiresConsent = true
            return
        }
        submitted = true
        retainedConflicts = []
        let selected = quality
        submission = Task { @MainActor in
            let conflicts = await AppDownloadRuntime.manager.retainedDownloadConflicts(galleries: request.galleries,
                                                                                quality: selected)
            guard !Task.isCancelled else { return }
            if !conflicts.isEmpty {
                retainedConflicts = conflicts
                submitted = false
                return
            }
            if !requiresConsent && DownloadNetworkPrompt.requiresConfirmation {
                requiresConsent = true
                submitted = false
                return
            }
            let placement = plan.asksForGroup
                ? (labelID.map(DownloadManager.StartPlacement.group) ?? .ungrouped)
                : plan.placement
            if plan.asksForGroup && rememberLabel {
                catalog.reload()
                catalog.setDefault(label.map(DownloadLabelCatalog.DefaultGroup.named) ?? .ungrouped)
            }
            // Ownership passes to the action service once the user confirms.
            // Dismissing the editor must not cancel a committed batch.
            let request = request
            Task { @MainActor in
                await GalleryActionService.shared.download(request.galleries, placement: placement, quality: selected)
                await request.didSubmit?()
            }
            close()
        }
    }
}

struct DefaultDownloadQualityView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("用于新下载。单次选择不会修改默认值。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                DownloadQualityChoices(selection: AppSettings.shared.defaultDownloadQuality) {
                    AppSettings.shared.defaultDownloadQuality = $0
                }
            }
            .frame(maxWidth: 560)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .background(EhColor.windowBackground)
        .ehPushedPageHeader("默认下载清晰度")
    }
}

private struct DownloadQualityChoices: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let selection: DownloadQuality
    let choose: (DownloadQuality) -> Void

    var body: some View {
        if typeSize.isAccessibilitySize {
            choices(columns: 1, minimum: 0)
        } else {
            ViewThatFits(in: .horizontal) {
                choices(columns: 2, minimum: 126)
                choices(columns: 1, minimum: 0)
            }
        }
    }

    private func choices(columns: Int, minimum: CGFloat) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: minimum), spacing: 9), count: columns), spacing: 9) {
            ForEach(DownloadQuality.allCases) { quality in
                let selected = quality == selection
                Button {
                    choose(quality)
                } label: {
                    HStack(spacing: 9) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(quality.title)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(EhColor.textPrimary)
                            if let detail = detail(for: quality) {
                                Text(detail).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 2)
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? EhColor.accent : EhColor.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(minHeight: 51)
                    .background(selected ? EhColor.accent.opacity(0.09) : EhColor.card,
                                in: RoundedRectangle(cornerRadius: 13))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13)
                            .strokeBorder(selected ? EhColor.accent.opacity(0.65) : EhColor.divider, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("download-quality-\(quality.rawValue)")
            }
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
