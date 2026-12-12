import SwiftUI

/// A draft uses integer half-stars so confirmation never submits a fractional average.
struct GalleryRatingDraft {
    private(set) var steps: Int

    init(average: Float) {
        let valid = average.isFinite ? min(5, max(0, average)) : 0
        steps = max(1, Int((valid * 2).rounded()))
    }

    var value: Float { Float(steps) / 2 }

    mutating func change(to step: Int) {
        steps = min(10, max(1, step))
    }
}

/// dialog_rate.xml as the content of the AlertDialog titled 评分: the rating word (16sp)
/// over an editable GalleryRatingBar, then 取消 / 确定 (GalleryDetailScene.RateDialogHelper).
struct GalleryRatingDialog<Accessory: View>: View {
    let onCancel: () -> Void
    let onConfirm: (Float) -> Void
    /// Test-only controls the offline fixture lays into the dialog.
    @ViewBuilder var accessory: () -> Accessory
    @State private var draft: GalleryRatingDraft

    private static var starSize: CGFloat { 48 }

    init(average: Float, onCancel: @escaping () -> Void, onConfirm: @escaping (Float) -> Void,
         @ViewBuilder accessory: @escaping () -> Accessory) {
        _draft = State(initialValue: GalleryRatingDraft(average: average))
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        self.accessory = accessory
    }

    var body: some View {
        EhAlertDialog(title: "评分", identifier: "gallery-rating-dialog",
                      buttons: [
                          EhDialogButton("取消", identifier: "gallery-rating-cancel", action: onCancel),
                          EhDialogButton("确定", identifier: "gallery-rating-confirm") { onConfirm(draft.value) },
                      ],
                      onCancel: onCancel) {
            VStack(spacing: 16) {
                accessory()
                Text(verbatim: GalleryRatingText.word(draft.value))
                    .font(.system(size: 16))
                    .foregroundStyle(EhColor.textPrimary)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("gallery-rating-draft")
                ratingBar
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private var ratingBar: some View {
        GalleryRatingStars(rating: draft.value, starSize: Self.starSize)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { event in
                    let fraction = min(1, max(0, event.location.x / (Self.starSize * 5)))
                    update(Int((fraction * 10).rounded(.up)))
                })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("星级")
            .accessibilityValue(String(format: "%.1f", draft.value))
            .accessibilityIdentifier("gallery-rating-stars")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: update(draft.steps + 1)
                case .decrement: update(draft.steps - 1)
                @unknown default: break
                }
            }
            .frame(maxWidth: .infinity)
    }

    private func update(_ step: Int) {
        let old = draft.steps
        draft.change(to: step)
        if draft.steps != old { Haptics.select() }
    }
}

extension GalleryRatingDialog where Accessory == EmptyView {
    init(average: Float, onCancel: @escaping () -> Void, onConfirm: @escaping (Float) -> Void) {
        self.init(average: average, onCancel: onCancel, onConfirm: onConfirm) { EmptyView() }
    }
}
