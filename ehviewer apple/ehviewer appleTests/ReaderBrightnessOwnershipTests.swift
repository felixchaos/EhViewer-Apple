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

    @Test func manualChangeSurvivesBothReadersClosingAfterAHandoff() {
        let display = Display()
        let control = ReaderBrightnessOwnership()
        let a = UUID(), b = UUID()
        control.update(a, endpoint: display.endpoint, percent: 25)
        control.update(b, endpoint: display.endpoint, percent: 40)
        display.value = 0.8
        control.remove(b)
        control.remove(a)
        #expect(display.value == 0.8)
        #expect(display.writes == [0.25, 0.40])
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

@MainActor
struct ReaderWindowHardwareOwnershipTests {
    private final class Window {
        var eligible = false
        var page: Int

        init(page: Int) { self.page = page }
    }

    @Test func mediaInputHandsOffOnceAndBrightnessReturnsToTheSurvivingReader() throws {
        let a = Window(page: 7)
        let b = Window(page: 19)
        let aID = UUID(), bID = UUID()
        var mounted: [ObjectIdentifier] = []
        var receiver: ((Float) -> Void)?
        var released = 0
        var resets = 0
        var reversed = false
        let input = ReaderVolumeOwnership<Window>(
            install: { window, next in mounted.append(ObjectIdentifier(window)); receiver = next; return true },
            stop: { released += 1; receiver = nil },
            recenter: { resets += 1 },
            reverse: { reversed }
        )
        var brightness: CGFloat = 0.65
        var writes: [CGFloat] = []
        let display = ReaderBrightnessOwnership.Endpoint(id: ObjectIdentifier(displayIdentity),
            read: { brightness }, write: { brightness = $0; writes.append($0) })
        let control = ReaderBrightnessOwnership()

        a.eligible = true
        input.update(aID, window: a, isEligible: { a.eligible }, onStep: { a.page += $0 ? 1 : -1 })
        input.update(bID, window: b, isEligible: { b.eligible }, onStep: { b.page += $0 ? 1 : -1 })
        control.update(aID, endpoint: display, percent: 25)
        let staleA = try #require(receiver)
        staleA(0.4)
        #expect(a.page == 8 && b.page == 19 && resets == 1)

        a.eligible = false
        b.eligible = true
        // A sees the focus change first. The already registered B takes over.
        input.update(aID, window: a, isEligible: { a.eligible }, onStep: { a.page += $0 ? 1 : -1 })
        control.update(bID, endpoint: display, percent: 40)
        let fromB = try #require(receiver)
        staleA(0.4)
        fromB(0.5)
        fromB(0.4)
        #expect(a.page == 8 && b.page == 20 && resets == 2)
        #expect(mounted == [ObjectIdentifier(a), ObjectIdentifier(b)] && released == 0)

        // Closing and remounting the non-owner cannot stop B.
        input.remove(aID)
        reversed = true
        fromB(0.6)
        #expect(a.page == 8 && b.page == 21 && resets == 3 && released == 0)
        input.update(aID, window: a, isEligible: { a.eligible }, onStep: { a.page += $0 ? 1 : -1 })
        a.eligible = true
        b.eligible = false
        input.remove(bID)
        control.remove(bID)
        #expect(brightness == 0.25 && released == 0)
        let currentA = try #require(receiver)
        fromB(0.6)
        currentA(0.6)
        #expect(a.page == 9 && b.page == 21 && resets == 4)

        input.remove(aID)
        control.remove(aID)
        currentA(0.6)
        #expect(released == 1 && a.page == 9 && resets == 4)
        #expect(writes == [0.25, 0.40, 0.25, 0.65])
    }

    @Test func twoEligibleRecipientsOrNoForegroundWindowDoNotAdvanceEither() throws {
        let a = Window(page: 1), b = Window(page: 1)
        var receiver: ((Float) -> Void)?
        var releases = 0
        let input = ReaderVolumeOwnership<Window>(
            install: { _, next in receiver = next; return true },
            stop: { releases += 1; receiver = nil },
            recenter: {},
            reverse: { false }
        )
        a.eligible = true
        let aID = UUID(), bID = UUID()
        input.update(aID, window: a, isEligible: { a.eligible }, onStep: { _ in a.page += 1 })
        input.update(bID, window: b, isEligible: { b.eligible }, onStep: { _ in b.page += 1 })
        let old = try #require(receiver)
        b.eligible = true
        old(0.4) // Check live eligibility even before a lifecycle callback catches up.
        #expect(releases == 1 && a.page == 1 && b.page == 1)
        a.eligible = false
        b.eligible = false
        input.remove(aID)
        old(0.4)
        #expect(receiver == nil && releases == 1 && a.page == 1 && b.page == 1)
    }

    private let displayIdentity = NSObject()
}
