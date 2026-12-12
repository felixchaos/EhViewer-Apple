//
//  EhTip.swift
//  ehviewer apple
//
//  Android's content tip (`tip` in widget_content_layout.xml): a TextView
//  228dp wide, centred, with its drawable above the text (drawablePadding 8dp)
//  in `TextAppearance.AppCompat.Medium` (18sp, secondary text). ContentLayout
//  shows it for empty lists and errors with `big_sad_pandroid`
//  (ContentLayout.java:353-355); a tap on it retries (363-364). History, Downloads
//  and the labels scene lay out their own tip the same way with their `big_*`
//  drawable and 16dp drawablePadding (scene_history.xml, scene_download.xml,
//  scene_label_list.xml).
//

import SwiftUI

struct EhTip: View {
    /// An asset converted from an Android drawable, tinted `drawableColorSecondary`.
    var drawable = "big_sad_pandroid"
    let text: String
    /// `android:drawablePadding`: 8dp in ContentLayout, 16dp in the library scenes.
    var drawablePadding: CGFloat = 8
    var identifier = "eh-tip"
    /// Android's tip retries on tap; nil leaves it inert.
    var onTap: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: drawablePadding) {
            // The big_* drawables are 120dp; their paths fill `drawableColorSecondary`.
            EhDrawableIcon(drawable, size: 120)
                .foregroundStyle(EhColor.drawableSecondary)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 18))
                .foregroundStyle(EhColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(width: 228)
        .contentShape(Rectangle())
        .onTapGesture { onTap?() }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(onTap == nil ? [] : .isButton)
    }
}
