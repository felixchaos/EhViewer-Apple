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
            List {
                ForEach(records, id: \.id) { record in
                    row(record)
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .ehPlainListRow()
                }
                // The drag handle reorders (RecyclerViewDragDropManager).
                .onMove { source, destination in
                    var reordered = records
                    reordered.move(fromOffsets: source, toOffset: destination)
                    do { try catalog.reorder(reordered) } catch { EhToast.failure("无法调整标签顺序") }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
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
            EhDrawableIcon("v_reorder_x24")
                .foregroundStyle(EhColor.drawablePrimary)
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
        }
        .background(EhColor.card)
        .overlay(alignment: .bottom) {
            Rectangle().fill(EhColor.divider).frame(height: 1).accessibilityHidden(true)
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

    /// NewLabelDialogHelper / RenameLabelDialogHelper: empty, 默认, then an existing label,
    /// the label being renamed included (containLabel has no exception).
    private func validationError(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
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
