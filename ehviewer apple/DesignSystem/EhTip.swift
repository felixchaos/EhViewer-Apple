//
//  EhTip.swift
//  ehviewer apple
//
//  Android's content tip (`tip` in widget_content_layout.xml): a TextView
//  228dp wide, centred, with its drawable above the text (drawablePadding 8dp)
//  in `TextAppearance.AppCompat.Medium` (18sp, secondary text). ContentLayout
//  shows it for empty lists and errors with `big_sad_pandroid`
//  (ContentLayout.java:353-355); a tap on it retries (363-364).
//

import SwiftUI

struct EhTip: View {
    /// An asset converted from an Android drawable, tinted `drawableColorSecondary`.
    var drawable = "big_sad_pandroid"
    let text: String
    /// Android's tip retries on tap; nil leaves it inert.
    var onTap: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 8) {
            // big_sad_pandroid is 120dp; its paths fill `drawableColorSecondary`.
            Image(drawable)
                .resizable()
                .frame(width: 120, height: 120)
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
        .accessibilityIdentifier("eh-tip")
        .accessibilityAddTraits(onTap == nil ? [] : .isButton)
    }
}
