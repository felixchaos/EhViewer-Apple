//
//  DownloadsListCard.swift
//  ehviewer apple
//
//  Android `item_download.xml`, bound by DownloadAdapter: the gallery list card's skeleton
//  (EhGalleryListCard) with the download's state, progress and a start / stop button.
//

#if os(iOS)
import SwiftUI
import EhModels
import EhDownload
import EhSettings

struct DownloadsListCard: View {
    let task: DownloadTask
    /// An import from an archive (📦) rather than a folder (📁).
    var isArchiveImport = false
    /// `起始页/总页数`.
    var readProgress: String?
    var isSelecting = false
    var isSelected = false
    var isDropTarget = false
    /// The cover opens detail and, while drag is on, also starts a reorder drag.
    let coverAction: EhGalleryRow.CoverAction
    let onRead: () -> Void
    let onStart: () -> Void
    let onStop: () -> Void
    let onLongPress: () -> Void
    let onToggle: () -> Void

    /// A reorder drag holds the cover from the long press until the touch ends. The cover
    /// follows the finger, so the touch ends inside the button: that is not a tap.
    @State private var isReordering = false

    private var gallery: GalleryInfo { task.gallery }
    private var gid: Int64 { gallery.gid }
    private var isImport: Bool { OfflineGallery.isImported(gid: gid, token: gallery.token) }
    /// bindProgress applies only while downloading; waiting shows its state.
    private var isDownloading: Bool { task.state == DownloadManager.stateDownload }
    /// The stop button shows while waiting or downloading, start otherwise.
    private var isQueued: Bool {
        task.state == DownloadManager.stateWait || task.state == DownloadManager.stateDownload
    }

    private var thumbSize: CGSize { EhGalleryListCard.thumbSize }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            cover
            details
                .frame(height: thumbSize.height)
                .contentShape(Rectangle())
                .onTapGesture { isSelecting ? onToggle() : onRead() }
                // A long press on the cover is the thumb's own (reload, or a drag).
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in onLongPress() })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // CardView.Reactive: card colour, 2dp corners and elevation, 2dp margin.
        .background(EhColor.card, in: RoundedRectangle(cornerRadius: 2))
        .overlay {
            // The checked state of MyEasyRecyclerView's custom choice.
            if isSelected {
                RoundedRectangle(cornerRadius: 2).fill(EhColor.accent.opacity(0.18))
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 2).strokeBorder(EhColor.accent, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .shadow(color: .black.opacity(0.18), radius: 1.5, y: 1)
        .padding(2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("download-card-\(gid)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: Text(isSelecting ? (isSelected ? "取消选择" : "选择") : "阅读")) {
            isSelecting ? onToggle() : onRead()
        }
        .accessibilityAction(named: Text("批量操作"), onLongPress)
    }

    // MARK: - Thumb

    private var cover: some View {
        let image = EhCoverThumbnail(url: gallery.thumb, size: thumbSize, cornerRadius: 0, contentMode: .fit)
        return Group {
            if isSelecting {
                // In selection the thumb only checks the row.
                image.contentShape(Rectangle()).onTapGesture(perform: onToggle)
                    .accessibilityHidden(true)
            } else {
                let button = Button {
                    if !isReordering { coverAction.perform() }
                } label: { image.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(coverAction.title)
                    .accessibilityIdentifier(coverAction.identifier)
                if let drag = coverAction.reorderDrag {
                    // onCheckCanStartDrag: a drag starts on the thumb.
                    button.simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.35, maximumDistance: 12)
                            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(drag.space)))
                            .onChanged { value in
                                guard case .second(true, let movement) = value else { return }
                                isReordering = true
                                if let movement { drag.changed(movement.location) }
                            }
                            .onEnded { value in
                                if case .second(true, let movement?) = value { drag.ended(movement.location) }
                                else { drag.ended(nil) }
                                // The button's tap is delivered with the same touch-up.
                                DispatchQueue.main.async { isReordering = false }
                            }
                    )
                    .id(drag.identity)
                } else {
                    button
                }
            }
        }
        .frame(width: thumbSize.width, height: thumbSize.height)
    }

    // MARK: - Text and state

    private var title: String {
        let title = gallery.suitableTitle(preferJpn: AppSettings.shared.showJpnTitle)
        guard isImport else { return title }
        return (isArchiveImport ? "📦 " : "📁 ") + title
    }

    private var details: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                // CardTitle: 16sp, two lines.
                Text(title)
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.label)
                    .lineLimit(2)
                    .padding(.top, 4)
                if !isDownloading {
                    // CardMessage: 14sp, one line.
                    Text(gallery.uploader ?? "")
                        .font(.system(size: 14))
                        .foregroundStyle(EhColor.secondaryLabel)
                        .lineLimit(1)
                        .padding(.top, 2)
                    // An import has no rating; Android shows five stars.
                    let rating = isImport ? 5 : Double(gallery.rating)
                    EhStarRating(rating: rating, starSize: 13, spacing: 1)
                        .padding(.top, 2)
                        .accessibilityLabel("评分 \(String(format: "%.1f", rating))")
                }
                Spacer(minLength: 0)
                if !isDownloading {
                    HStack(spacing: 0) {
                        categoryBadge
                        if let readProgress {
                            // ReadProgress: 14sp beside the category.
                            Text(readProgress)
                                .font(.system(size: 14))
                                .foregroundStyle(EhColor.secondaryLabel)
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .accessibilityLabel("阅读进度 \(readProgress)")
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            VStack(alignment: .trailing, spacing: 0) {
                if isDownloading {
                    progress
                } else {
                    Text(stateText)
                        .font(.system(size: 14))
                        .foregroundStyle(EhColor.accent)
                        .lineLimit(1)
                        .padding(.trailing, 16)
                        .padding(.bottom, 4)
                }
                actionButton
                    .padding(.trailing, 8)
            }
        }
    }

    /// The category badge; an import is 本地导入 in green (DownloadAdapter: 0xFF4CAF50).
    private var categoryBadge: some View {
        Text(isImport ? "本地导入" : gallery.category.name.uppercased())
            .font(.system(size: 14))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(isImport ? Color(hex: 0x4CAF50) : gallery.category.color)
    }

    /// bindForState: an imported gallery is always finished; a failure with pages left
    /// counts them.
    private var stateText: String {
        if isImport { return "已完成" }
        switch task.state {
        case DownloadManager.stateNone: return "未启动"
        case DownloadManager.stateWait: return "等待中"
        case DownloadManager.stateFinish: return "已完成"
        case DownloadManager.stateFailed:
            let missing = gallery.pages - task.downloadedPages
            return gallery.pages > 0 && missing > 0 ? "\(missing) 未完成" : "失败"
        default: return ""
        }
    }

    /// bindProgress: `finished/total` and `speed/S` above the bar; indeterminate while the
    /// page count is unknown.
    private var progress: some View {
        let total = gallery.pages
        let known = total > 0
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(known ? "\(task.downloadedPages)/\(total)" : "")
                    .accessibilityIdentifier("download-card-pages-\(gid)")
                Spacer(minLength: 8)
                Text(Self.byteCount(max(0, task.speed)) + "/S")
                    .padding(.trailing, 8)
            }
            .font(.system(size: 12))
            .foregroundStyle(EhColor.secondaryLabel)
            .lineLimit(1)
            DownloadsProgressBar(fraction: known ? Double(task.downloadedPages) / Double(total) : nil)
                .padding(.trailing, 8)
                .padding(.vertical, 4)
        }
        .padding(.leading, 8)
        .frame(maxWidth: .infinity)
    }

    private var actionButton: some View {
        Button(action: isQueued ? onStop : onStart) {
            Image(systemName: isQueued ? "pause.fill" : "play.fill")
                .font(.system(size: 18))
                .foregroundStyle(EhColor.secondaryLabel)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isQueued ? "停止" : "开始")
        .accessibilityIdentifier("download-card-action-\(gid)")
        .allowsHitTesting(!isSelecting)
    }

    /// FileUtils.humanReadableByteCount(bytes, si: false).
    static func byteCount(_ bytes: Int64) -> String {
        guard bytes >= 1024 else { return "\(bytes) B" }
        let exponent = min(6, Int(log(Double(bytes)) / log(1024)))
        let prefix = Array("KMGTPE")[exponent - 1]
        return String(format: "%.1f %@iB", Double(bytes) / pow(1024, Double(exponent)), String(prefix))
    }
}

/// A horizontal ProgressBar; nil runs the indeterminate sweep.
private struct DownloadsProgressBar: View {
    let fraction: Double?

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Rectangle().fill(EhColor.accent.opacity(0.25))
                if let fraction {
                    Rectangle().fill(EhColor.accent)
                        .frame(width: width * min(1, max(0, fraction)))
                } else {
                    TimelineView(.animation) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                        Rectangle().fill(EhColor.accent)
                            .frame(width: width * 0.3)
                            .offset(x: (width * 1.3) * phase - width * 0.3)
                    }
                }
            }
            .clipped()
        }
        .frame(height: 4)
        .accessibilityElement()
        .accessibilityLabel("下载进度")
        .accessibilityValue(fraction.map { "\(Int($0 * 100))%" } ?? "")
    }
}
#endif
