import Foundation
import Testing
@testable import ehviewer_apple

@MainActor
struct ReaderBrightnessOwnershipTests {
    private final class Display {
        var value: CGFloat
        var writes: [CGFloat] = []

        init(_ value: CGFloat = 0.65) { self.value = value }

        var endpoint: ReaderBrightnessOwnership.Endpoint {
            .init(id: ObjectIdentifier(self), read: { self.value }, write: {
                self.value = $0
                self.writes.append($0)
            })
        }
    }

    @Test func enablingAndAdjustingOnlyRestoresOneBaseline() {
        let display = Display()
        let control = ReaderBrightnessOwnership()
        let reader = UUID()
        control.update(reader, endpoint: display.endpoint, percent: 25)
        control.update(reader, endpoint: display.endpoint, percent: 40)
        control.update(reader, endpoint: display.endpoint, percent: 40)
        control.update(reader, endpoint: display.endpoint, percent: nil)
        control.remove(reader)
        #expect(display.writes == [0.25, 0.40, 0.65])
    }

    @Test func freshForegroundEntryCapturesCurrentDisplayInsteadOfOldBaseline() {
        let display = Display()
        let control = ReaderBrightnessOwnership()
        let reader = UUID()
        control.update(reader, endpoint: display.endpoint, percent: 25)
        control.update(reader, endpoint: display.endpoint, percent: nil)
        #expect(display.value == 0.65)
        display.value = 0.80
        control.update(reader, endpoint: display.endpoint, percent: 25)
        control.remove(reader)
        #expect(display.writes == [0.25, 0.65, 0.25, 0.80])
    }

    @Test func unrelatedBrightnessChangeIsNeverRestoredOver() {
        let display = Display()
        let control = ReaderBrightnessOwnership()
        let reader = UUID()
        control.update(reader, endpoint: display.endpoint, percent: 25)
        display.value = 0.80
        control.remove(reader)
        #expect(display.value == 0.80)
        #expect(display.writes == [0.25])
    }

    @Test func adjustmentAfterOutsideChangeRetainsNewSystemBaseline() {
        let display = Display()
        let control = ReaderBrightnessOwnership()
        let reader = UUID()
        control.update(reader, endpoint: display.endpoint, percent: 25)
        display.value = 0.80
        control.update(reader, endpoint: display.endpoint, percent: 40)
        control.remove(reader)
        #expect(display.writes == [0.25, 0.40, 0.80])
    }

    @Test func replacingReaderInheritsBaselineAndIgnoresStaleCleanup() {
        let display = Display()
        let control = ReaderBrightnessOwnership()
        let old = UUID()
        let new = UUID()
        control.update(old, endpoint: display.endpoint, percent: 25)
        control.update(new, endpoint: display.endpoint, percent: 40)
        control.remove(old)
        control.update(old, endpoint: nil, percent: 25)
        #expect(display.writes == [0.25, 0.40])
        control.remove(new)
        #expect(display.writes == [0.25, 0.40, 0.65])
    }

    @Test func missingScreenAndUnchangedBrightnessDoNotWrite() {
        let display = Display()
        let control = ReaderBrightnessOwnership()
        let reader = UUID()
        control.update(reader, endpoint: nil, percent: 25)
        control.update(reader, endpoint: display.endpoint, percent: 65)
        control.update(reader, endpoint: nil, percent: 65)
        #expect(display.writes.isEmpty)
    }
}
