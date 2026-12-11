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

struct GalleryRatingDialog: View {
    let onCancel: () -> Void
    let onConfirm: (Float) -> Void
    @State private var draft: GalleryRatingDraft

    init(average: Float, onCancel: @escaping () -> Void, onConfirm: @escaping (Float) -> Void) {
        _draft = State(initialValue: GalleryRatingDraft(average: average))
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    var body: some View {
        ZStack {
            #if os(iOS)
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture(perform: onCancel)
                .accessibilityHidden(true)
            #endif
            VStack(spacing: 12) {
                Text("评分")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Text(String(format: "%.1f", draft.value))
                    .monospacedDigit()
                    .accessibilityIdentifier("gallery-rating-draft")
                ratingBar
                HStack(spacing: 20) {
                    Spacer()
                    Button("取消", action: onCancel)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("gallery-rating-cancel")
                    Button("确定") { onConfirm(draft.value) }
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("gallery-rating-confirm")
                }
                .buttonStyle(.borderless)
                .padding(.top, 8)
            }
            .padding(20)
            .frame(maxWidth: 330)
            .background(EhColor.windowBackground, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 20)
            .accessibilityElement(children: .contain)
            .accessibilityAction(.escape, onCancel)
        }
    }

    private var ratingBar: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                ForEach(0..<5) { index in
                    Image(systemName: star(at: index))
                        .font(.system(size: 28))
                        // RatingBarTheme: yellow_800 stars.
                        .foregroundStyle(EhColor.ratingStar)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { event in
                    let fraction = min(1, max(0, event.location.x / max(geometry.size.width, 1)))
                    update(Int((fraction * 10).rounded(.up)))
                })
        }
        .frame(width: 220, height: 44)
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
    }

    private func update(_ step: Int) {
        let old = draft.steps
        draft.change(to: step)
        if draft.steps != old { Haptics.select() }
    }

    private func star(at index: Int) -> String {
        let fill = draft.steps - index * 2
        return fill >= 2 ? "star.fill" : fill == 1 ? "star.leadinghalf.filled" : "star"
    }
}
