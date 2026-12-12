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

struct LocalAccountAvatarEditor: View {
    let memberID: String
    @State private var showOptions: Bool
    @State private var imageImport = LocalAppearanceImageImport()

    init(memberID: String, startsExpanded: Bool = false) {
        self.memberID = memberID
        _showOptions = State(initialValue: startsExpanded)
    }

    var body: some View {
        let profile = AccountProfileStore.shared
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showOptions.toggle()
            } label: {
                HStack {
                    Text("编辑头像")
                    Spacer()
                    Image(systemName: showOptions ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityValue(showOptions ? Text("已展开") : Text("已折叠"))
            .accessibilityIdentifier("account-avatar-edit")

            if showOptions {
                choice("从相册中选择", id: "account-avatar-photo") {
                    imageImport.pick(.photos, write: profile.beginAvatarImport(for: memberID))
                }
                choice("从文件选取", id: "account-avatar-file") {
                    imageImport.pick(.files, write: profile.beginAvatarImport(for: memberID))
                }
                if profile.avatar != nil {
                    choice("移除头像", id: "account-avatar-remove", role: .destructive) {
                        imageImport.retire()
                        do { try profile.resetAvatar(for: memberID) }
                        catch { imageImport.failure = "无法移除头像。" }
                    }
                }
            }
        }
        .buttonStyle(.borderless)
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

    private func choice(_ title: LocalizedStringKey, id: String, role: ButtonRole? = nil,
                        action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Text(title)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier(id)
    }
}
