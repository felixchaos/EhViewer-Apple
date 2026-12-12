//
//  EhDrawableIcon.swift
//  ehviewer apple
//
//  An Android vector drawable from the asset catalog (`res/drawable/<name>.xml`, converted to a
//  template SVG by scripts/android_vector_to_imageset.py). Android tints these per use, so the
//  icon takes the current foreground style: the caller sets the tint the Android view sets.
//

import SwiftUI

struct EhDrawableIcon: View {
    let name: String
    /// The drawable's own size: 24dp icons, 16dp marks, 120dp `big_*` tips.
    var size: CGFloat = 24

    init(_ name: String, size: CGFloat = 24) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image(name)
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}
