import SwiftUI
import EhSettings

/// Startup selection is a draft until the user explicitly confirms a site.
struct SelectSiteView: View {
    let onComplete: () -> Void

    @State private var selectedSite: EhSite?
    @State private var showsSelectionError = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("选择站点")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("select-site-title")

                VStack(alignment: .leading, spacing: 2) {
                    option(.eHentai, title: "E-Hentai", identifier: "select-site-public")
                    option(.exHentai, title: "ExHentai", identifier: "select-site-restricted")
                }

                Text("ExHentai 需要具备访问权限的账号。以访客身份浏览将使用 E-Hentai。")
                    .font(EhFont.caption)
                    .foregroundStyle(EhColor.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)

                if showsSelectionError {
                    Text("请选择站点")
                        .font(EhFont.caption)
                        .foregroundStyle(EhColor.danger)
                        .accessibilityIdentifier("select-site-required")
                }
            }
            .frame(maxWidth: 420, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("select-site-list")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                HStack {
                    Spacer()
                    Button("确定", action: confirmSelection)
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("select-site-confirm")
                }
                .frame(maxWidth: 420)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: .infinity)
            .background(EhColor.background)
        }
        .background(EhColor.background)
    }

    private func option(_ site: EhSite, title: String, identifier: String) -> some View {
        let selected = selectedSite == site
        return Button {
            selectedSite = site
            showsSelectionError = false
            Haptics.tap()
        } label: {
            Label(title, systemImage: selected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(selected ? EhColor.accent : EhColor.label)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func confirmSelection() {
        guard let selectedSite else {
            showsSelectionError = true
            return
        }
        AppSettings.shared.gallerySite = selectedSite
        AppSettings.shared.hasSelectedSite = true
        onComplete()
    }
}

#Preview {
    SelectSiteView(onComplete: {})
}
