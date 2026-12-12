//
//  DownloadsLabelsScene.swift
//  ehviewer apple
//
//  Android DownloadLabelsScene: a pushed Toolbar page 下载标签 with 添加, one row per label
//  (delete, the name, a drag handle). Tapping a name renames it. The dialogs are Android's
//  EditTextDialogBuilder and AlertDialog: OK only, a tap outside cancels, and a validation
//  error keeps the dialog open under the field (NewLabelDialogHelper / RenameLabelDialogHelper).
//

#if os(iOS)
import SwiftUI
import EhDatabase

struct DownloadsLabelsScene: View {
    private var catalog: DownloadLabelCatalog { .shared }

    private enum Dialog {
        case create
        case rename(DownloadLabelRecord)
        case delete(DownloadLabelRecord)
    }

    @State private var dialog: Dialog?
    @State private var text = ""
    @State private var error: String?
    /// A handle drag in progress (RecyclerViewDragDropManager): the row and the live order.
    @State private var drag: RowDrag?
    @State private var rowHeight: CGFloat = 48

    private struct RowDrag {
        let id: Int64
        let start: Int
        var order: [Int64]
        var translation: CGFloat = 0
    }

    var body: some View {
        content
            .ehPushedPageHeader("下载标签") {
                Button {
                    open(.create, text: "")
                } label: { EhDrawableIcon("v_plus_dark_x24") }
                .accessibilityLabel("添加")
                .accessibilityIdentifier("download-label-manager-add")
            }
            .ehWindowOverlay(isPresented: dialog != nil) { dialogView }
    }

    @ViewBuilder
    private var content: some View {
        let records = catalog.records.filter { $0.id != nil }
        if records.isEmpty {
            EhTip(drawable: "big_label", text: "这里是下载标签", drawablePadding: 16,
                  identifier: "download-labels-empty")
        } else {
            let rows = arranged(records)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows, id: \.id) { record in
                        let dragged = drag?.id == record.id
                        row(record)
                            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { if $0 > 0 { rowHeight = $0 } }
                            .offset(y: dragged ? draggedOffset(record, in: rows) : 0)
                            .shadow(color: .black.opacity(dragged ? 0.3 : 0), radius: 8, y: 3)
                            .zIndex(dragged ? 1 : 0)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: drag?.order)
            }
            .accessibilityIdentifier("download-labels-list")
        }
    }

    /// item_download_label: delete (48dp), the name (16sp, 48dp high), the drag handle, a
    /// divider, all on `contentColorPrimary`.
    private func row(_ record: DownloadLabelRecord) -> some View {
        HStack(spacing: 0) {
            Button { open(.delete(record), text: "") } label: {
                EhDrawableIcon("v_delete_x24")
                    .foregroundStyle(EhColor.drawablePrimary)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("删除标签")
            .accessibilityIdentifier("manage-download-label-delete-\(record.label)")
            Button { open(.rename(record), text: record.label) } label: {
                Text(record.label)
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.textPrimary)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityHint("重命名标签")
            .accessibilityIdentifier("manage-download-label-\(record.label)")
            // onCheckCanStartDrag: only the handle starts a drag.
            EhDrawableIcon("v_reorder_x24")
                .foregroundStyle(EhColor.drawablePrimary)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
                .background {
                    EhScrollCellPan(start: .anyMove) { phase, value in dragHandle(record, phase, value) }
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("manage-download-label-handle-\(record.label)")
        }
        .background(EhColor.card)
        .overlay(alignment: .bottom) {
            Rectangle().fill(EhColor.divider).frame(height: 1).accessibilityHidden(true)
        }
    }

    // MARK: - Handle drag (DownloadManager.moveLabel at the drop)

    private func arranged(_ records: [DownloadLabelRecord]) -> [DownloadLabelRecord] {
        guard let order = drag?.order else { return records }
        let byID = Dictionary(records.compactMap { record in record.id.map { ($0, record) } },
                              uniquingKeysWith: { first, _ in first })
        let rows = order.compactMap { byID[$0] }
        return rows.count == records.count ? rows : records
    }

    /// The dragged row stays under the finger while the others take their new slots.
    private func draggedOffset(_ record: DownloadLabelRecord, in rows: [DownloadLabelRecord]) -> CGFloat {
        guard let drag, let slot = rows.firstIndex(where: { $0.id == record.id }) else { return 0 }
        return drag.translation - CGFloat(slot - drag.start) * rowHeight
    }

    /// Only the start names the row: the lazy stack may hand the anchor to another row.
    private func dragHandle(_ record: DownloadLabelRecord, _ phase: EhScrollCellPan.Phase,
                            _ value: EhScrollCellPan.Value) {
        let records = catalog.records.filter { $0.id != nil }
        switch phase {
        case .began:
            guard drag == nil, let id = record.id,
                  let start = records.firstIndex(where: { $0.id == id }) else { return }
            drag = RowDrag(id: id, start: start, order: records.compactMap(\.id), translation: value.translation.height)
        case .changed:
            guard var current = drag, rowHeight > 0 else { return }
            current.translation = value.translation.height
            let target = min(max(current.start + Int((current.translation / rowHeight).rounded()), 0),
                             current.order.count - 1)
            if let from = current.order.firstIndex(of: current.id), from != target {
                current.order.remove(at: from)
                current.order.insert(current.id, at: target)
            }
            drag = current
        case .ended:
            guard let current = drag else { return }
            drag = nil
            let byID = Dictionary(records.compactMap { record in record.id.map { ($0, record) } },
                                  uniquingKeysWith: { first, _ in first })
            let reordered = current.order.compactMap { byID[$0] }
            guard reordered.count == records.count, reordered.map(\.id) != records.map(\.id) else { return }
            do { try catalog.reorder(reordered) } catch { EhToast.failure("无法调整标签顺序") }
        case .cancelled:
            drag = nil
        }
    }

    // MARK: - Dialogs

    private func open(_ dialog: Dialog, text: String) {
        self.text = text
        error = nil
        self.dialog = dialog
    }

    @ViewBuilder
    private var dialogView: some View {
        switch dialog {
        case .create:
            EhTextFieldDialog(title: "新标签", text: $text, hint: "下载标签", error: error,
                              identifier: "download-label-dialog", fieldIdentifier: "download-label-name-field",
                              buttons: [EhDialogButton("确定", identifier: "download-label-dialog-ok") { create(text) }],
                              onCancel: { dialog = nil })
        case .rename(let record):
            EhTextFieldDialog(title: "重命名标签", text: $text, hint: "下载标签", error: error,
                              identifier: "download-label-dialog", fieldIdentifier: "download-label-name-field",
                              buttons: [EhDialogButton("确定", identifier: "download-label-dialog-ok") {
                                  rename(record, to: text)
                              }],
                              onCancel: { dialog = nil })
        case .delete(let record):
            EhMessageDialog(title: "删除标签", message: "删除“\(record.label)”？",
                            identifier: "download-label-delete-dialog",
                            buttons: [EhDialogButton("确定", identifier: "download-label-delete-ok") {
                                dialog = nil
                                delete(record)
                            }],
                            onCancel: { dialog = nil })
        case nil:
            EmptyView()
        }
    }

    // MARK: - Mutations (NewLabelDialogHelper / RenameLabelDialogHelper)

    /// NewLabelDialogHelper / RenameLabelDialogHelper, on the text as typed (no trimming):
    /// empty, exactly 默认, then an existing label, the label being renamed included
    /// (containLabel has no exception). Spaces and any other name are accepted.
    private func validationError(_ name: String) -> String? {
        if name.isEmpty { return "标签文本为空" }
        if name == "默认" { return "“默认”是无效标签" }
        if catalog.records.contains(where: { $0.label == name }) { return "标签已存在" }
        return nil
    }

    private func create(_ raw: String) {
        if let message = validationError(raw) { error = message; return }
        do {
            try catalog.create(raw)
            dialog = nil
        }
        catch EhDatabase.DownloadLabelMutationError.duplicateName { error = "标签已存在" }
        catch DownloadLabelCatalog.MutationError.invalidName { error = "标签名称无效" }
        catch { self.error = "无法创建标签" }
    }

    private func rename(_ record: DownloadLabelRecord, to raw: String) {
        if let message = validationError(raw) { error = message; return }
        dialog = nil
        Task {
            do { try await catalog.rename(record, to: raw) }
            catch EhDatabase.DownloadLabelMutationError.duplicateName { EhToast.failure("标签已存在") }
            catch DownloadLabelCatalog.MutationError.invalidName { EhToast.failure("标签名称无效") }
            catch { EhToast.failure("无法重命名标签") }
        }
    }

    private func delete(_ record: DownloadLabelRecord) {
        Task {
            do { try await catalog.delete(record) }
            catch { EhToast.failure("无法删除标签") }
        }
    }
}
#endif
