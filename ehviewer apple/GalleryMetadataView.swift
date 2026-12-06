import SwiftUI
import EhModels

@MainActor
struct GalleryMetadata {
    struct Field: Identifiable {
        enum Action {
            case copy(String)
            case parent(GalleryInfo)
        }

        let id: String
        let label: String
        let value: String
        let action: Action?

        init(_ id: String, _ label: String, _ value: String?, copy: Bool = true) {
            self.id = id
            self.label = label
            self.value = value ?? ""
            action = copy ? value.flatMap { $0.isEmpty ? nil : .copy($0) } : nil
        }

        init(parent: String?, currentGID: Int64) {
            id = "parent"
            label = "父画廊"
            value = parent ?? ""
            if let parent, case .detail(let gid, let token)? = GallerySearchLink(parent), gid != currentGID {
                action = .parent(GalleryInfo(gid: gid, token: token))
            } else {
                action = nil
            }
        }
    }

    let fields: [Field]

    init(_ detail: GalleryDetail, link: String?) {
        let info = detail.info
        fields = [
            .init("gid", "Gid", info.gid > 0 ? String(info.gid) : nil),
            .init("token", "Token", info.token),
            .init("url", "链接", link),
            .init("title", "标题", info.title),
            .init("title-jpn", "日文标题", info.titleJpn),
            .init("thumb", "缩略图", info.thumb),
            .init("category", "分类", info.category.displayName),
            .init("uploader", "上传者", info.uploader),
            .init("posted", "上传时间", info.posted),
            .init(parent: detail.parent, currentGID: info.gid),
            .init("visible", "可见性", detail.visible),
            .init("language", "语言", detail.language),
            .init("pages", "页数", String(info.pages)),
            .init("size", "大小", detail.size),
            .init("favorite-count", "收藏次数", String(detail.favoriteCount)),
            .init("favorited", "收藏", String(detail.isFavorited)),
            .init("rating-count", "评价次数", String(detail.ratingCount)),
            .init("rating", "评分", String(info.rating)),
            .init("torrent-count", "种子个数", String(detail.torrentCount)),
            .init("torrent-url", "种子", detail.torrentUrl),
            .init("favorite-name", "收藏夹名称", info.favoriteName)
        ]
    }
}

struct GalleryMetadataView: View {
    let metadata: GalleryMetadata
    let parentDestination: (GalleryInfo) -> WorkspaceGalleryDestination
    @State private var parent: WorkspaceGalleryDestination?
    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
    @State private var clipboardReadback: String?
    #endif

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                columns("键", "值")
                    .foregroundStyle(EhColor.secondaryLabel)
                    .accessibilityAddTraits(.isHeader)
                Divider()
                ForEach(metadata.fields) { field in
                    row(field)
                    Divider()
                }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityIdentifier("gallery-info-scroll")
        .navigationTitle("画廊信息")
        #if os(iOS)
        .ehHidesTabBar()
        #endif
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        #endif
        .navigationDestination(item: $parent) { route in
            // Break the type recursion: parent detail can open another metadata page.
            AnyView(route.view())
        }
        #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
        .safeAreaInset(edge: .bottom) {
            if let clipboardReadback {
                Text(clipboardReadback).accessibilityIdentifier("gallery-info-fixture-copied")
            }
        }
        #endif
    }

    @ViewBuilder private func row(_ field: GalleryMetadata.Field) -> some View {
        if let action = field.action {
            Button {
                switch action {
                case .copy(let value):
                    GalleryActionService.shared.copyGalleryText(value)
                    #if EH_OFFLINE_UI_FIXTURE && targetEnvironment(simulator)
                    if EhOfflineUIFixture.galleryInfoMode != nil {
                        clipboardReadback = UIPasteboard.general.string
                    }
                    #endif
                    EhToast.success("已复制到剪贴板")
                case .parent(let gallery):
                    parent = parentDestination(gallery)
                }
            } label: {
                columns(field.label, field.value)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(field.label)
            .accessibilityValue(field.value)
            .accessibilityIdentifier("gallery-info-\(field.id)")
        } else {
            columns(field.label, field.value)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("gallery-info-\(field.id)")
        }
    }

    private func columns(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(label)
                .padding(.horizontal, 8)
                .frame(width: 90, alignment: .leading)
            // Text(verbatim:) avoids interpreting a title or URL as Markdown.
            Text(verbatim: value)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.body)
        .foregroundStyle(EhColor.label)
        .padding(.vertical, 8)
        .frame(minHeight: 44, alignment: .leading)
    }
}
