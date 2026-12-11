//
//  DownloadsLabelsScene.swift
//  ehviewer apple
//
//  Android DownloadLabelsScene: a pushed Toolbar page 下载标签 with 添加, one row per label
//  (delete, the name, a drag handle). Tapping a name renames it.
//

#if os(iOS)
import SwiftUI
import EhDatabase

struct DownloadsLabelsScene: View {
    private var catalog: DownloadLabelCatalog { .shared }

    @State private var isAdding = false
    @State private var newName = ""
    @State private var renaming: DownloadLabelRecord?
    @State private var renameText = ""
    @State private var deleting: DownloadLabelRecord?

    var body: some View {
        content
            .ehPushedPageHeader("下载标签") {
                Button {
                    newName = ""
                    isAdding = true
                } label: {
                    Image(systemName: "plus").frame(minWidth: 28, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("添加")
                .accessibilityIdentifier("download-label-manager-add")
            }
            .alert("新标签", isPresented: $isAdding) {
                TextField("下载标签", text: $newName)
                    .accessibilityIdentifier("download-label-name-field")
                Button("取消", role: .cancel) {}
                Button("确定") { create(newName) }
            }
            .alert("重命名标签", isPresented: Binding(
                get: { renaming != nil },
                set: { if !$0 { renaming = nil } }
            ), presenting: renaming) { record in
                TextField("下载标签", text: $renameText)
                    .accessibilityIdentifier("download-label-name-field")
                Button("取消", role: .cancel) {}
                Button("确定") { rename(record, to: renameText) }
            }
            .alert("删除标签", isPresented: Binding(
                get: { deleting != nil },
                set: { if !$0 { deleting = nil } }
            ), presenting: deleting) { record in
                Button("取消", role: .cancel) {}
                Button("确定", role: .destructive) { delete(record) }
            } message: { record in
                Text("删除“\(record.label)”？")
            }
    }

    @ViewBuilder
    private var content: some View {
        let records = catalog.records.filter { $0.id != nil }
        if records.isEmpty {
            EhContentTip(symbol: "tag", text: "这里是下载标签")
                .accessibilityIdentifier("download-labels-empty")
        } else {
            List {
                ForEach(records, id: \.id) { record in
                    row(record)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(EhColor.background)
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

    /// item_download_label: delete (48dp), the name (16sp, 48dp high), the drag handle.
    private func row(_ record: DownloadLabelRecord) -> some View {
        HStack(spacing: 0) {
            Button { deleting = record } label: {
                Image(systemName: "trash")
                    .font(.system(size: 18))
                    .foregroundStyle(EhColor.secondaryLabel)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("删除标签")
            .accessibilityIdentifier("manage-download-label-delete-\(record.label)")
            Button {
                renameText = record.label
                renaming = record
            } label: {
                Text(record.label)
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.label)
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityHint("重命名标签")
            .accessibilityIdentifier("manage-download-label-\(record.label)")
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 18))
                .foregroundStyle(EhColor.tertiaryLabel)
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Mutations (NewLabelDialogHelper / RenameLabelDialogHelper)

    /// Android keeps its dialog open with the error; an iOS alert closes, so it is a toast.
    private func validationError(_ raw: String, except current: String? = nil) -> String? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "标签文本为空" }
        if name == "默认" { return "“默认”是无效标签" }
        if name != current, catalog.records.contains(where: { $0.label == name }) { return "标签已存在" }
        return nil
    }

    private func create(_ raw: String) {
        if let error = validationError(raw) { EhToast.failure(error); return }
        do { try catalog.create(raw) }
        catch EhDatabase.DownloadLabelMutationError.duplicateName { EhToast.failure("标签已存在") }
        catch DownloadLabelCatalog.MutationError.invalidName { EhToast.failure("标签名称无效") }
        catch { EhToast.failure("无法创建标签") }
    }

    private func rename(_ record: DownloadLabelRecord, to raw: String) {
        if let error = validationError(raw, except: record.label) { EhToast.failure(error); return }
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
