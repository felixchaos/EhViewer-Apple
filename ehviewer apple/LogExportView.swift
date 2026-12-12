//
//  LogExportView.swift
//  ehviewer apple
//
//  日志导出视图 — 设置「高级 › 导出日志」打开
//

import SwiftUI
import UniformTypeIdentifiers

struct LogExportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var logContent: String = "加载中..."
    @State private var logSize: String = ""
    @State private var logFiles: [URL] = []
    @State private var showShareSheet = false
    @State private var exportURL: URL?

    var body: some View {
        #if os(iOS)
        // A Toolbar activity in the sheet it opens in: back arrow, 导出 and 清除.
        content.ehToolbarActivity(.sheet)
        #else
        NavigationStack {
            content.toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        #endif
    }

    private var content: some View {
        VStack(spacing: 0) {
            // 状态栏
            HStack {
                Label("日志文件: \(logFiles.count) 个", systemImage: "doc.text")
                Spacer()
                Text(logSize)
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(EhColor.card)

            // 日志内容预览
            ScrollView {
                Text(logContent)
                    .font(.system(.caption2, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .textSelection(.enabled)
            }
        }
        .ehPushedPageHeader("诊断日志") {
            Button(action: exportLog) { EhDrawableIcon("v_share_primary_x48") }
                .accessibilityLabel("导出")
                .accessibilityIdentifier("log-export-share")
                .disabled(logFiles.isEmpty)
            Button {
                LogManager.shared.clearLogs()
                loadLogs()
            } label: { EhDrawableIcon("v_delete_dark_x24") }
                .accessibilityLabel("清除")
                .accessibilityIdentifier("log-export-clear")
        }
        .task { loadLogs() }
        #if os(iOS)
        .sheet(isPresented: $showShareSheet) {
            if let url = exportURL {
                ShareSheet(items: [url])
            }
        }
        #endif
    }

    private func loadLogs() {
        logFiles = LogManager.shared.allLogFiles()
        let size = LogManager.shared.totalLogSize()
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        logSize = formatter.string(fromByteCount: size)

        if logFiles.isEmpty {
            logContent = "(暂无日志)"
            return
        }

        // 只加载最新的日志文件内容 (最多 200 行)
        if let latest = logFiles.first,
           let content = try? String(contentsOf: latest, encoding: .utf8) {
            let lines = content.components(separatedBy: "\n")
            if lines.count > 200 {
                logContent = "… (共 \(lines.count) 行, 显示最新 200 行)\n\n"
                    + lines.suffix(200).joined(separator: "\n")
            } else {
                logContent = content
            }
        } else {
            logContent = "(无法读取日志)"
        }
    }

    private func exportLog() {
        guard let url = LogManager.shared.exportCombinedLog() else { return }

        #if os(iOS)
        exportURL = url
        showShareSheet = true
        #elseif os(macOS)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = url.lastPathComponent
        panel.title = "导出诊断日志"
        if panel.runModal() == .OK, let dest = panel.url {
            try? FileManager.default.copyItem(at: url, to: dest)
        }
        #endif
    }
}

// MARK: - iOS ShareSheet wrapper

#if os(iOS)
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var onCompletion: (@MainActor (Bool) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let onCompletion {
            controller.completionWithItemsHandler = { _, completed, _, _ in
                Task { @MainActor in onCompletion(completed) }
            }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
