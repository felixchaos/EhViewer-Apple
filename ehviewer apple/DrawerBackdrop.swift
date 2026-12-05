#if os(iOS)
import PhotosUI
import SwiftUI

/// A device-wide appearance preference, separate from every account avatar.
@MainActor @Observable
final class DrawerBackdrop {
    static let shared: DrawerBackdrop = {
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        if EhOfflineUIFixture.enabled {
            return DrawerBackdrop(directory: URL.temporaryDirectory
                .appendingPathComponent("OfflineDrawerBackdrop", isDirectory: true))
        }
        #endif
        return DrawerBackdrop(directory: URL.applicationSupportDirectory
            .appendingPathComponent("DrawerBackdrop", isDirectory: true))
    }()

    private static let storageID = "background"
    @ObservationIgnored private let files: AccountAvatarFiles
    private(set) var image: UIImage?

    init(directory: URL) {
        files = AccountAvatarFiles(directory: directory)
        image = files.load(for: Self.storageID).flatMap(UIImage.init(data:))
    }

    /// Call with a normalized, bounded static image, never with original personal metadata.
    func replace(with png: Data) throws {
        guard let image = UIImage(data: png), image.size.width > 0, image.size.height > 0 else {
            throw AccountAvatarFiles.ImportError.invalidImage
        }
        try files.save(png, for: Self.storageID)
        self.image = image
    }

    func restoreDefault() throws {
        try files.reset(for: Self.storageID)
        image = nil
    }
}

struct DrawerBackdropEditor: View {
    let backdrop: DrawerBackdrop
    let onClose: () -> Void
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var photo: PhotosPickerItem?
    @State private var importTask: Task<Void, Never>?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            List {
                Button("从照片选取") { showPhotos = true }
                    .accessibilityIdentifier("drawer-background-photo")
                Button("从文件选取") { showFiles = true }
                    .accessibilityIdentifier("drawer-background-file")
                if backdrop.image != nil {
                    Button("恢复默认", role: .destructive) {
                        do { try backdrop.restoreDefault() }
                        catch { failure = "无法恢复默认背景。" }
                    }
                    .accessibilityIdentifier("drawer-background-reset")
                }
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if let sample = EhOfflineUIFixture.drawerBackdropSample {
                    Button("导入测试背景") { importFile(sample) }
                        .accessibilityIdentifier("drawer-background-sample")
                }
                #endif
            }
            .disabled(importTask != nil)
            .navigationTitle("侧栏背景")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", action: onClose)
                        .accessibilityIdentifier("drawer-background-close")
                }
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { importFile(url) }
            else { failure = "无法读取背景图片。" }
        }
        .onChange(of: photo) { _, selection in
            guard let selection else { return }
            load {
                guard let image = try await selection.loadTransferable(type: PickedLocalAppearanceImage.self) else {
                    throw AccountAvatarFiles.ImportError.invalidImage
                }
                return image.png
            }
        }
        .onDisappear {
            importTask?.cancel()
            importTask = nil
        }
        .alert("侧栏背景", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("确定") { failure = nil }
        } message: {
            Text(failure ?? "")
        }
    }

    private func importFile(_ url: URL) {
        load {
            try await Task.detached(priority: .userInitiated) {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                return try AccountAvatarFiles.importImage(from: url)
            }.value
        }
    }

    private func load(_ decode: @escaping @MainActor () async throws -> Data) {
        guard importTask == nil else { return }
        importTask = Task {
            defer {
                if !Task.isCancelled {
                    photo = nil
                    importTask = nil
                }
            }
            do {
                let normalized = try await decode()
                try Task.checkCancellation()
                try backdrop.replace(with: normalized)
            } catch {
                if !Task.isCancelled { failure = "无法设置侧栏背景。" }
            }
        }
    }
}
#endif
