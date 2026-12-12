import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct LocalAccountAvatar: View {
    let bytes: Data?
    var size: CGFloat

    private var image: Image? {
        #if os(macOS)
        bytes.flatMap { NSImage(data: $0) }.map { Image(nsImage: $0) }
        #else
        bytes.flatMap { UIImage(data: $0) }.map { Image(uiImage: $0) }
        #endif
    }

    var body: some View {
        Group {
            if let image {
                image.resizable().scaledToFill()
            } else {
                // Android's default avatar: a white figure on `colorPrimary`.
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.43))
                    .foregroundStyle(EhColor.onPrimary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(EhColor.primary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// The drawer avatar's editor: a Toolbar activity holding the avatar rows.
struct LocalAccountAvatarScene: View {
    let memberID: String

    var body: some View {
        EhPreferenceList {
            LocalAccountAvatarEditor(memberID: memberID, startsExpanded: true)
                .id(memberID)
        }
        .ehPushedPageHeader("头像")
    }
}

/// The local avatar's choices as preference rows. On the account page they hide under an
/// 编辑头像 row until it is tapped; the drawer's editor opens them expanded.
struct LocalAccountAvatarEditor: View {
    let memberID: String
    private let startsExpanded: Bool
    @State private var showOptions: Bool
    @State private var imageImport = LocalAppearanceImageImport()

    init(memberID: String, startsExpanded: Bool = false) {
        self.memberID = memberID
        self.startsExpanded = startsExpanded
        _showOptions = State(initialValue: startsExpanded)
    }

    var body: some View {
        let profile = AccountProfileStore.shared
        VStack(spacing: 0) {
            if !startsExpanded {
                EhPreference(title: "编辑头像", summary: showOptions ? "已展开" : "已折叠",
                             identifier: "account-avatar-edit") { showOptions.toggle() }
            }
            if showOptions {
                EhPreference(title: "从相册中选择", identifier: "account-avatar-photo") {
                    imageImport.pick(.photos, write: profile.beginAvatarImport(for: memberID))
                }
                .ehPreferenceDivider(!startsExpanded)
                EhPreference(title: "从文件选取", identifier: "account-avatar-file") {
                    imageImport.pick(.files, write: profile.beginAvatarImport(for: memberID))
                }
                .ehPreferenceDivider()
                if profile.avatar != nil {
                    EhPreference(title: "移除头像", identifier: "account-avatar-remove") {
                        imageImport.retire()
                        do { try profile.resetAvatar(for: memberID) }
                        catch { imageImport.failure = "无法移除头像。" }
                    }
                    .ehPreferenceDivider()
                }
            }
        }
        .modifier(LocalAppearanceImagePickers(editor: imageImport))
        .onChange(of: memberID) { imageImport.retire() }
        .ehWindowOverlay(isPresented: imageImport.failure != nil) {
            EhMessageDialog(title: "头像", message: imageImport.failure ?? "",
                            identifier: "account-avatar-error-dialog",
                            buttons: [EhDialogButton("确定", identifier: "account-avatar-error-ok") {
                                imageImport.failure = nil
                            }],
                            onCancel: { imageImport.failure = nil })
        }
    }
}
