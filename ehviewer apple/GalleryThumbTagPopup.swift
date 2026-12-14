//
//  GalleryThumbTagPopup.swift
//  ehviewer apple
//
//  GalleryListScene.buildChipGroup and onThumbItemClick. The chip group (ChipGroup of
//  item_chip_tag: tagBackgroundColor chips with white 14sp text, 5dp in from the top and the
//  start) shows a gallery's list tags in the item dialog's header and in the PopupWindow a tap
//  on a list card's thumbnail opens (list_thumb_popupwindow): as wide as the card less the
//  thumbnail and as high as the thumbnail, at the thumbnail's end, on `popupWindowStyle`,
//  sliding in from and out to the end (pop_enter / pop_exit, 200 ms). The popup is outside
//  touchable and not focusable: a touch anywhere else dismisses it and still reaches what is
//  under it.
//

import SwiftUI
import EhModels
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#endif

/// buildChipGroup: one chip per list tag (its Chinese name or the part after the namespace),
/// or the single inert 暂无预览标签 chip when the list gave none.
struct GalleryTagChipGroup: View {
    let gallery: GalleryInfo
    var onTag: ((String) -> Void)?
    /// onTagLongClick: GalleryListSceneDialog.showTagLongPressDialog (the popup's chips only).
    var onTagLongPress: ((String) -> Void)? = nil
    var identifierPrefix: String? = nil
    /// A long press already handled the touch its Button would end with.
    @State private var longPressed: String?

    var body: some View {
        GalleryTagFlowLayout {
            ForEach(chips, id: \.tag) { chip in
                Button {
                    if longPressed == chip.tag { longPressed = nil; return }
                    onTag?(chip.tag)
                } label: {
                    GalleryTagChip(text: chip.label, fill: EhColor.tagBackground)
                }
                .buttonStyle(.plain)
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    guard let onTagLongPress, !chip.tag.isEmpty else { return }
                    longPressed = chip.tag
                    onTagLongPress(chip.tag)
                })
                // 暂无预览标签 is a plain chip, not a dimmed button.
                .allowsHitTesting(onTag != nil && !chip.tag.isEmpty)
                .accessibilityIdentifier(identifierPrefix.map { "\($0)\(chip.tag)" } ?? "")
            }
        }
        .padding(.leading, 5)
        .padding(.top, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chips: [(tag: String, label: String)] {
        guard let tags = gallery.simpleTags, !tags.isEmpty else { return [("", "暂无预览标签")] }
        return tags.map { ($0, EhGalleryRow.tagLabel($0)) }
    }
}

#if os(iOS)
/// The open popup: the gallery and, in global coordinates, its card's thumbnail and card.
struct GalleryThumbTagPopupAnchor {
    let gallery: GalleryInfo
    let thumb: CGRect
    let card: CGRect

    /// PopupWindow(popView, view.getWidth() - thumb.getWidth(), thumb.getHeight()) shown at
    /// the thumbnail's top end (showAtLocation(location[0] + thumb.getWidth(), location[1])).
    var frame: CGRect {
        CGRect(x: thumb.maxX, y: thumb.minY, width: max(0, card.width - thumb.width), height: thumb.height)
    }
}

struct GalleryThumbTagPopup: View {
    let anchor: GalleryThumbTagPopupAnchor
    /// onTagClick, onTagLongClick, the chip group's click (onItemClick) and long click
    /// (onItemLongClick), and a touch outside (PopupWindow.setOutsideTouchable).
    let onTag: (String) -> Void
    let onTagLongPress: (String) -> Void
    let onOpen: () -> Void
    let onItemLongPress: () -> Void
    let onOutsideTouch: () -> Void

    var body: some View {
        let frame = anchor.frame
        GeometryReader { geometry in
            let window = geometry.frame(in: .global)
            content
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX - window.minX, y: frame.minY - window.minY)
                .background {
                    EhOutsideTouchWatcher(inside: frame, onOutside: onOutsideTouch)
                        .frame(width: 0, height: 0)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        }
        .ignoresSafeArea()
        .transition(.offset(x: frame.width))
    }

    private var content: some View {
        ScrollView {
            GalleryTagChipGroup(gallery: anchor.gallery, onTag: onTag, onTagLongPress: onTagLongPress,
                                identifierPrefix: "gallery-thumb-tag-")
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .onLongPressGesture(minimumDuration: 0.5, perform: onItemLongPress)
        .background(EhColor.popupWindow)
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("gallery-thumb-tag-popup")
        .accessibilityAction(named: Text("查看详情"), onOpen)
        .accessibilityAction(.escape, onOutsideTouch)
    }
}

/// A touch outside an outside-touchable PopupWindow (ACTION_OUTSIDE) dismisses it while the
/// touch goes on to the window under it. The view is a zero-size anchor that takes no touch;
/// while it is in a window, a passive recognizer on that window reports every touch that
/// starts outside `inside` (global coordinates).
private struct EhOutsideTouchWatcher: UIViewRepresentable {
    let inside: CGRect
    let onOutside: () -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.inside = inside
        anchor.onOutside = onOutside
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) {
        anchor.detach()
    }

    final class Anchor: UIView {
        var inside: CGRect = .zero
        var onOutside: () -> Void = {}
        private var watcher: TouchWatcher?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            let watcher = TouchWatcher { [weak self] point in
                guard let self, !inside.contains(point) else { return }
                let report = onOutside
                DispatchQueue.main.async { report() }
            }
            window.addGestureRecognizer(watcher)
            self.watcher = watcher
        }

        func detach() {
            guard let watcher else { return }
            watcher.view?.removeGestureRecognizer(watcher)
            self.watcher = nil
        }
    }

    /// Sees each touch begin, in window coordinates, without taking part: it never recognizes,
    /// cancels, delays or blocks anything, and fails once it has reported.
    final class TouchWatcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
        private let onTouch: (CGPoint) -> Void

        init(onTouch: @escaping (CGPoint) -> Void) {
            self.onTouch = onTouch
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            for touch in touches { onTouch(touch.location(in: nil)) }
            state = .failed
        }
    }
}
#endif
