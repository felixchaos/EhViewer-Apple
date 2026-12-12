//
//  EhShowcaseGuide.swift
//  ehviewer apple
//
//  Android's first-run coach mark (ShowcaseView 5.4 `withMaterialShowcase`, style `Guide`): the
//  whole window under `guideBackgroundColor`, a 48dp clear circle around the target, a title
//  (AppCompat.Title, 20sp) and a text (Subhead, 16sp) in inverse colours, and a bold 知道了
//  button at the bottom end (button_guide.xml). It blocks every touch until 知道了 is tapped.
//  Each guide shows once per install (Settings.getGuide*).
//

import SwiftUI

/// The library scenes' guides, keyed as Android's Settings keys (true until dismissed).
enum EhLibraryGuide: String, CaseIterable {
    case collections = "guide_collections"
    case downloadThumb = "guide_download_thumb"
    case downloadLabels = "guide_download_labels"
}

struct EhShowcaseGuide: View {
    let title: String
    let text: String
    /// The target's centre in global (window) coordinates; nil is Android's PointTarget for the
    /// right drawer: the window's right edge, a third of the way down.
    var target: CGPoint? = nil
    let identifier: String
    let onDismiss: () -> Void

    /// `showcase_radius_material`.
    private let radius: CGFloat = 48

    var body: some View {
        GeometryReader { geometry in
            // Laid out over the whole window, status bar included, as the activity's overlay is.
            let insets = geometry.safeAreaInsets
            let frame = geometry.frame(in: .global)
            let window = CGRect(x: frame.minX - insets.leading, y: frame.minY - insets.top,
                                width: frame.width + insets.leading + insets.trailing,
                                height: frame.height + insets.top + insets.bottom)
            let center = target.map { CGPoint(x: $0.x - window.minX, y: $0.y - window.minY) }
                ?? CGPoint(x: window.width, y: window.height / 3)
            ZStack(alignment: .topLeading) {
                EhColor.guideBackground
                    .mask {
                        Rectangle()
                            .overlay {
                                Circle()
                                    .frame(width: 2 * radius, height: 2 * radius)
                                    .position(center)
                                    .blendMode(.destinationOut)
                            }
                            .compositingGroup()
                    }
                    // blockAllTouches
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(EhColor.onToolbar)
                        .accessibilityAddTraits(.isHeader)
                    Text(text)
                        .font(.system(size: 16))
                        .foregroundStyle(EhColor.onToolbar.opacity(0.7))
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24)
                // The text takes the larger free area: below a target in the upper half of the
                // window, else under the toolbar (shots 18 and 25: 14dp below it).
                .padding(.top, target != nil && center.y < window.height / 2
                         ? center.y + radius + 16 : insets.top + 56 + 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onDismiss) {
                    Text("知道了")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 36)
                        .background(.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 2))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(identifier)-got-it")
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 12)
                .padding(.bottom, insets.bottom + 16)
            }
            .frame(width: window.width, height: window.height)
            .offset(x: -insets.leading, y: -insets.top)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier(identifier)
    }
}
