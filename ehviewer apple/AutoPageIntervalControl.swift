//
//  AutoPageIntervalControl.swift
//  ehviewer apple
//
//  The reader settings' auto-page slider (ImageReaderView). Settings itself
//  shows Android's seek bar row instead.
//

import SwiftUI
import EhSettings

/// Android offers up to 15 seconds. Legacy Apple intervals stay visible
/// and effective until the user deliberately changes them.
struct AutoPageIntervalControl: View {
    let accessibilityID: String
    private var seconds: Int { AppSettings.shared.autoPageInterval }

    var body: some View {
        let range = AppSettings.autoPageSliderRange
        VStack(alignment: .leading, spacing: 8) {
            Text("自动翻页间隔：\(seconds) 秒")
                .accessibilityIdentifier(accessibilityID + "-label")
            Slider(value: Binding(
                get: { Double(min(seconds, range.upperBound)) },
                set: { AppSettings.shared.autoPageInterval = Int($0) }
            ), in: Double(range.lowerBound)...Double(range.upperBound), step: 1) {
                Text("自动翻页间隔")
            }
            .accessibilityIdentifier(accessibilityID)
            .accessibilityValue("\(seconds) 秒")
            if seconds > range.upperBound {
                Button("设为 \(range.upperBound) 秒") {
                    AppSettings.shared.autoPageInterval = range.upperBound
                }
                .accessibilityIdentifier(accessibilityID + "-reset-legacy")
            }
        }
    }
}
