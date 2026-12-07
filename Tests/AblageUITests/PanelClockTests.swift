import AppKit
import Testing
@testable import AblageCore
@testable import AblageUI

final class TestClock: @unchecked Sendable {
    var date: Date
    init(_ date: Date) { self.date = date }
}

/// Relative times: card and preview read one clock; compact cards use the short form.
@Suite("Relative Zeit")
@MainActor
struct PanelClockTests {
    @Test func cardAndPreviewAgree() throws {
        let (context, dir) = try makeContext()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = TestClock(base)
        context.now = { clock.date }
        context.store.now = { clock.date }
        let id = try insertTexts(["Hallo"], into: context.store)[0]

        clock.date = base.addingTimeInterval(3 * 60 + 50)
        let model = PanelModel(context: context)
        model.prepareForShow(list: .history)
        // Time passes, the panel clock has not ticked yet.
        clock.date = base.addingTimeInterval(4 * 60 + 5)
        model.togglePreview()
        let item = try #require(model.preview.current)
        #expect(item.id == id)

        // The same expressions as CardHeader and PreviewHeader.
        let card = GermanFormat.relativeTime(item.lastCopiedAt, now: model.now)
        let preview = PreviewHeader.subtitle(for: item, now: model.preview.clock)
        #expect(card == "vor 3 Min.")
        #expect(preview.hasPrefix(card), "Karte: \(card), Vorschau: \(preview)")
        #expect(model.preview.clock == model.now)
        _ = dir
    }

    @Test func previewWithoutPanelUsesTheContextClock() throws {
        let (context, dir) = try makeContext()
        let clock = TestClock(Date(timeIntervalSince1970: 1_800_000_000))
        context.now = { clock.date }
        let preview = PreviewController(context: context)
        #expect(preview.clock == clock.date)
        _ = dir
    }

    @Test func shortRelativeTime() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 15))!
        func text(_ date: Date) -> String { GermanFormat.shortRelativeTime(date, now: now, calendar: calendar) }
        #expect(text(now) == "Jetzt")
        #expect(text(now.addingTimeInterval(-59)) == "Jetzt")
        #expect(text(now.addingTimeInterval(-60)) == "1 Min.")
        #expect(text(now.addingTimeInterval(-59 * 60)) == "59 Min.")
        #expect(text(now.addingTimeInterval(-3 * 3600)) == "3 Std.")
        #expect(text(calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 23))!) == "Gestern")
        #expect(text(calendar.date(from: DateComponents(year: 2026, month: 11, day: 12, hour: 12))!) == "12. Nov.")
        #expect(text(calendar.date(from: DateComponents(year: 2025, month: 11, day: 12, hour: 12))!) == "12.11.25")
    }
}
