import EhAPI
import EhModels
import SwiftUI

@MainActor @Observable
final class DrawerImageQuota {
    private(set) var snapshot: HomeDetail?
    private(set) var loading = false
    private(set) var failed = false

    @ObservationIgnored private var member: String?
    @ObservationIgnored private var requestID: UUID?

    func invalidate() {
        member = nil
        requestID = nil
        loading = false
        failed = false
        snapshot = nil
    }

    func refresh(member newMember: String?, force: Bool = false,
                 currentMember: @escaping @MainActor () -> String?,
                 fetch: @escaping @MainActor () async -> HomeDetail?) {
        if member != newMember {
            invalidate()
            member = newMember
        }
        guard let newMember, requestID == nil, force || snapshot == nil else { return }
        let request = UUID()
        requestID = request
        loading = true
        failed = false
        Task { [weak self] in
            let incoming = await fetch()
            guard let self, self.requestID == request else { return }
            guard currentMember() == newMember else { self.invalidate(); return }
            self.requestID = nil
            self.loading = false
            if let incoming, incoming.totalLimit > 0 {
                self.snapshot = incoming
            } else {
                self.snapshot = nil
                self.failed = true
            }
        }
    }
}

#if os(iOS)
struct DrawerImageQuotaView: View {
    let state: DrawerImageQuota
    let refresh: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button {
                    if state.snapshot == nil { refresh() }
                    else { expanded.toggle() }
                } label: {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(EhColor.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("android-drawer-quota")
                Button(action: refresh) {
                    Group {
                        if state.loading { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.clockwise") }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(EhColor.drawablePrimary)
                .accessibilityLabel("刷新图片配额")
                .accessibilityIdentifier("android-drawer-quota-refresh")
                .disabled(state.loading)
            }
            if expanded, let quota = state.snapshot {
                VStack(alignment: .leading, spacing: 5) {
                    if let gp = quota.gpBreakdown {
                        sourceRow("画廊浏览", gp.galleryVisits, id: "gallery")
                        sourceRow("种子下载", gp.torrentCompletions, id: "torrent")
                        sourceRow("归档下载", gp.archiveDownloads, id: "archive")
                        sourceRow("Hentai@Home", gp.hentaiAtHome, id: "hath")
                    } else {
                        Text("GP 来源明细暂不可用")
                            .accessibilityIdentifier("android-drawer-quota-sources-unavailable")
                    }
                    Text("重置费用：\(quota.resetCost) GP")
                        .accessibilityIdentifier("android-drawer-quota-reset-cost")
                }
                .font(.caption)
                .foregroundStyle(EhColor.textSecondary)
                .padding(.bottom, 8)
            }
        }
        .padding(.horizontal, 16)
    }

    private func sourceRow(_ title: String, _ amount: Int, id: String) -> some View {
        Text(verbatim: "\(title)：\(amount) GP")
            .accessibilityIdentifier("android-drawer-quota-source-\(id)")
    }

    private var summary: String {
        if state.failed { return "图片配额暂不可用" }
        if let quota = state.snapshot { return "图片配额 \(quota.currentUsed) / \(quota.totalLimit)" }
        return state.loading ? "正在读取图片配额" : "图片配额"
    }
}
#endif
