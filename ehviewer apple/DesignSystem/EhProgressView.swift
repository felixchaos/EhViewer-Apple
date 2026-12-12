//
//  EhProgressView.swift
//  ehviewer apple
//
//  `com.hippo.widget.ProgressView` in style `ProgressView` (styles.xml): Material's
//  indeterminate circle, 48dp, its arc in `progressColor`. Pages show it while they load
//  (a web view, a list being read) in place of an iOS spinner.
//

import SwiftUI

struct EhProgressView: View {
    var size: CGFloat = 48
    var tint: EhRole = EhColor.progress

    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            // The arc grows and shrinks every 1.333 s while it turns once every 2 s.
            let cycle = time.truncatingRemainder(dividingBy: 1.333) / 1.333
            let eased = 0.5 - cos(cycle * .pi * 2) / 2
            let head = time.truncatingRemainder(dividingBy: 2) / 2
            Circle()
                .trim(from: 0, to: 0.03 + 0.72 * eased)
                .stroke(tint, style: StrokeStyle(lineWidth: size / 12, lineCap: .square))
                .rotationEffect(.degrees(head * 360 + cycle * 180 - 90))
                .padding(size / 12)
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel("加载中")
        .accessibilityAddTraits(.updatesFrequently)
    }
}
