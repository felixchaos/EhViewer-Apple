import SwiftUI
import EhModels

struct GalleryVersionPicker: View {
    let versions: [NewVersion]
    let onSelect: (NewVersion) -> Void
    let onCancel: () -> Void

    var body: some View {
        ZStack {
            #if os(iOS)
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)
                .accessibilityHidden(true)
            #endif
            VStack(alignment: .leading, spacing: 12) {
                Text("新版本")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .vertical) {
                    rows
                    ScrollView { rows }
                }
                HStack {
                    Spacer()
                    Button("取消", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("gallery-version-cancel")
                }
            }
            .padding(20)
            .frame(maxWidth: 400)
            .background(EhColor.windowBackground, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape, onCancel)
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(versions, id: \.gid) { version in
                Divider()
                Button {
                    onSelect(version)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: version.name)
                            .foregroundStyle(EhColor.textPrimary)
                        if !version.posted.isEmpty {
                            Text(verbatim: version.posted)
                                .font(.caption)
                                .foregroundStyle(EhColor.textSecondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("gallery-version-\(version.gid)")
            }
            Divider()
        }
    }
}
