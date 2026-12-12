#if os(iOS)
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
    @ObservationIgnored private var latestWrite = UUID()
    private(set) var image: UIImage?

    init(directory: URL) {
        files = AccountAvatarFiles(directory: directory)
        image = files.load(for: Self.storageID).flatMap(UIImage.init(data:))
    }

    func beginImport() -> LocalAppearanceImageWrite {
        let id = UUID()
        latestWrite = id
        return LocalAppearanceImageWrite(isCurrent: { [weak self] in self?.latestWrite == id },
                                         commit: { [weak self] png in
            guard let self, latestWrite == id else { return }
            try persist(png)
            latestWrite = UUID()
        })
    }

    func replace(with png: Data) throws {
        try beginImport().commit(png)
    }

    /// Call with a normalized, bounded static image, never with original personal metadata.
    private func persist(_ png: Data) throws {
        guard let image = UIImage(data: png), image.size.width > 0, image.size.height > 0 else {
            throw AccountAvatarFiles.ImportError.invalidImage
        }
        try files.save(png, for: Self.storageID)
        self.image = image
    }

    func restoreDefault() throws {
        latestWrite = UUID()
        try files.reset(for: Self.storageID)
        image = nil
    }
}

struct DrawerBackdropEditor: View {
    let backdrop: DrawerBackdrop
    let onClose: () -> Void
    @State private var imageImport = LocalAppearanceImageImport()

    var body: some View {
        NavigationStack {
            List {
                Button("从相册中选择") { imageImport.pick(.photos, write: backdrop.beginImport()) }
                    .accessibilityIdentifier("drawer-background-photo")
                Button("从文件选取") { imageImport.pick(.files, write: backdrop.beginImport()) }
                    .accessibilityIdentifier("drawer-background-file")
                if backdrop.image != nil {
                    Button("恢复默认", role: .destructive) {
                        imageImport.retire()
                        do { try backdrop.restoreDefault() }
                        catch { imageImport.failure = "无法恢复默认背景。" }
                    }
                    .accessibilityIdentifier("drawer-background-reset")
                }
                #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                if let sample = EhOfflineUIFixture.drawerBackdropSample {
                    Button("导入测试背景") { imageImport.importFile(sample, write: backdrop.beginImport()) }
                        .accessibilityIdentifier("drawer-background-sample")
                }
                #endif
            }
            .navigationTitle("侧栏背景")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", action: onClose)
                        .accessibilityIdentifier("drawer-background-close")
                }
            }
        }
        .modifier(LocalAppearanceImagePickers(editor: imageImport))
        .ehWindowOverlay(isPresented: imageImport.failure != nil) {
            EhMessageDialog(title: "侧栏背景", message: imageImport.failure ?? "",
                            identifier: "drawer-background-error-dialog",
                            buttons: [EhDialogButton("确定") { imageImport.failure = nil }],
                            onCancel: { imageImport.failure = nil })
        }
    }
}
#endif
