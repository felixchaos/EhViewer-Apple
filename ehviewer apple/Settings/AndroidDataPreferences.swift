//
//  AndroidDataPreferences.swift
//  ehviewer apple
//
//  高级's 导出数据 (ExportDataPreference) and 导入数据 (AdvancedFragment.importData): the
//  database file of EhDB.exportDB / EhDB.importDB, which Android's 导入数据 reads too.
//

import SwiftUI
import EhDatabase
import EhDownload
import EhSettings
import UniformTypeIdentifiers

struct AndroidDataPreferences: View {
    @Environment(\.ehDialogs) private var dialogs
    @State private var export: AndroidDataDocument?
    @State private var showsImporter = false
    @State private var isWorking = false

    var body: some View {
        // ExportDataPreference: a TaskPreference (progress dialog, then a toast). Android writes
        // the file to its external data folder; here the system exporter places it in Files.
        EhPreference(title: "导出数据", summary: "保存数据至外置存储器，例如下载列表，书签列表",
                     identifier: "settings-export-data", enabled: !isWorking) { exportData() }
            .ehPreferenceDivider()
            .fileExporter(isPresented: Binding(get: { export != nil }, set: { if !$0 { finishExport() } }),
                          document: export, contentTypes: [AndroidDataDocument.contentType],
                          defaultFilename: export?.filename) { result in
                switch result {
                case .success(let url): EhToast.success("已导出数据至 \(url.path(percentEncoded: false))")
                case .failure: EhToast.failure("导出数据失败")
                }
                finishExport()
            } onCancellation: {
                finishExport()
            }
        // AdvancedFragment.importData lists the files in that folder; the system file picker
        // is the chooser here. Then ProgressHelper's 数据加载中 … and a toast.
        EhPreference(title: "导入数据", summary: "从外置存储器导入数据",
                     identifier: "settings-import-data", enabled: !isWorking) {
            #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
            if let fixture = EhOfflineUIFixture.injectedImportURL {
                importData(from: fixture, securityScoped: false)
                return
            }
            #endif
            showsImporter = true
        }
        .ehPreferenceDivider()
        // File providers often mark a SQLite export as generic data; the import validates it.
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): importData(from: url, securityScoped: true)
            case .failure: EhToast.failure("无法读取文件")
            }
        }
    }

    private func exportData() {
        guard !isWorking else { return }
        isWorking = true
        dialogs?.present(EhProgressDialog())
        Task { @MainActor in
            defer {
                isWorking = false
                dialogs?.dismiss()
            }
            // ReadableTime.getFilenamableTime + ".db".
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss-SSS"
            let filename = formatter.string(from: Date()) + ".db"
            let folder = FileManager.default.temporaryDirectory
                .appendingPathComponent("android-export-\(UUID().uuidString)", isDirectory: true)
            let file = folder.appendingPathComponent(filename)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                try await AppDownloadRuntime.manager.exportAndroidData(to: file)
                export = AndroidDataDocument(file: file)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                EhToast.failure("导出数据失败")
            }
        }
    }

    private func finishExport() {
        guard let export else { return }
        try? FileManager.default.removeItem(at: export.file.deletingLastPathComponent())
        self.export = nil
    }

    private func importData(from url: URL, securityScoped: Bool) {
        guard !isWorking else { return }
        isWorking = true
        dialogs?.present(EhProgressDialog(message: "数据加载中 …"))
        let historyLimit = AppSettings.shared.historyInfoSize
        Task { @MainActor in
            defer {
                isWorking = false
                dialogs?.dismiss()
            }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    let scoped = securityScoped && url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try AndroidData(contentsOf: url)
                }.value
                // importDB reports 10% once the file is open.
                dialogs?.present(EhProgressDialog(message: "10% 数据加载中 …"))
                try await AppDownloadRuntime.manager.importAndroidData(data, historyLimit: historyLimit)
                // Quick searches and filters are held by their stores; the rest is observed.
                SavedSearchCatalog.shared.reload()
                if let rules = try? EhDatabase.shared.getAllFilters() {
                    GalleryFilterStore.shared.reload(rules)
                }
                EhToast.success("导入数据成功")
            } catch {
                EhToast.failure("无法读取文件")
            }
        }
    }
}

/// The export handed to the system exporter.
struct AndroidDataDocument: FileDocument {
    static let contentType = UTType(filenameExtension: "db") ?? .data
    static var readableContentTypes: [UTType] { [contentType] }

    let file: URL
    var filename: String { file.deletingPathExtension().lastPathComponent }

    init(file: URL) {
        self.file = file
    }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(url: file, options: .immediate)
    }
}
