import AppKit
import Foundation
import Testing
@testable import AblageCore
@testable import AblageUI

@Suite("German texts and layout")
struct FormatAndLayoutTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    @Test func relativeTime() {
        let now = date(2026, 12, 6, 15, 0)
        func text(_ date: Date) -> String { GermanFormat.relativeTime(date, now: now, calendar: calendar) }
        #expect(text(now) == "Gerade eben")
        #expect(text(now.addingTimeInterval(-59)) == "Gerade eben")
        #expect(text(now.addingTimeInterval(-60)) == "vor 1 Min.")
        #expect(text(now.addingTimeInterval(-59 * 60)) == "vor 59 Min.")
        #expect(text(now.addingTimeInterval(-3 * 3600)) == "vor 3 Std.")
        #expect(text(date(2026, 12, 5, 23, 30)) == "Gestern")
        #expect(text(date(2026, 11, 12)) == "12. Nov.")
        #expect(text(date(2025, 11, 12)) == "12.11.2025")
    }

    @Test func numbersAndQuestions() {
        #expect(GermanFormat.number(1234) == "1.234")
        #expect(GermanFormat.characters(1) == "1 Zeichen")
        #expect(GermanFormat.characters(12345) == "12.345 Zeichen")
        #expect(GermanFormat.host(of: URL(string: "https://www.tagesschau.de/x")!) == "tagesschau.de")
        #expect(GermanFormat.host(of: URL(string: "mailto:jana@example.com")!) == "jana@example.com")
        #expect(GermanFormat.deleteQuestion(count: 1) == "Eintrag löschen?")
        #expect(GermanFormat.deleteQuestion(count: 3) == "3 Einträge löschen?")
        #expect(GermanFormat.deleteQuestion(count: 1200) == "1.200 Einträge löschen?")
    }

    @Test @MainActor func footerLines() async throws {
        let (context, dir) = try makeContext()
        let store = context.store
        let text = try insertTexts(["Hallo Welt"], into: store)[0]
        #expect(GermanFormat.footer(for: try #require(store.item(text))) == "10 Zeichen")

        let link = try insertTexts(["https://www.tum.de/studium"], into: store)[0]
        #expect(GermanFormat.footer(for: try #require(store.item(link))) == "tum.de")

        let color = try insertTexts(["#FF6B35"], into: store)[0]
        let colorItem = try #require(store.item(color))
        if colorItem.kind == .color { #expect(GermanFormat.footer(for: colorItem) == "RGB 255, 107, 53") }

        // Unknown content: its size instead of "0 Zeichen".
        let unknown = try await store.insert(PasteboardSnapshot(items: [PasteboardSnapshot.Item(representations: [
            .init(type: "com.example.private-format", data: Data(repeating: 7, count: 2048)),
        ])]), options: InsertOptions(source: nil)).item
        #expect(!GermanFormat.footer(for: unknown).contains("Zeichen"))
        #expect(GermanFormat.footer(for: unknown) == GermanFormat.bytes(unknown.byteSize))
        _ = dir
    }

    @Test func metrics() {
        let regular = PanelMetrics(height: PanelMetrics.defaultHeight)
        #expect(!regular.isCompact)
        #expect(PanelMetrics(height: PanelMetrics.compactThreshold - 1).isCompact)
        #expect(!PanelMetrics(height: PanelMetrics.compactThreshold).isCompact)

        let card = regular.cardSize(stripHeight: 240)
        #expect(card.height == CGFloat(218))
        #expect(card.width < card.height)
        // Very tall panels keep a sane card width.
        #expect(PanelMetrics(height: 700).cardSize(stripHeight: 640).width == CGFloat(340))
        // Compact cards are landscape.
        let compact = PanelMetrics(height: 170).cardSize(stripHeight: 110)
        #expect(compact.width > compact.height)
        #expect(regular.headerHeight(cardHeight: 100) == CGFloat(40))
        #expect(regular.headerHeight(cardHeight: 1000) == CGFloat(58))
        #expect(PanelMetrics(height: 170).headerHeight(cardHeight: 100) == CGFloat(26))
    }

    @Test @MainActor func panelHeightIsClamped() {
        let minimum = CGFloat(Preferences.minimumPanelHeight)
        #expect(PanelWindowController.clampedHeight(10, visibleHeight: 1000) == minimum)
        #expect(PanelWindowController.clampedHeight(300, visibleHeight: 1000) == 300)
        #expect(PanelWindowController.clampedHeight(900, visibleHeight: 1000) == 600)
        #expect(PanelWindowController.clampedHeight(300.4, visibleHeight: 1000) == 300)
        // Tiny screens never go below the minimum.
        #expect(PanelWindowController.clampedHeight(300, visibleHeight: 100) == minimum)
    }

    @Test @MainActor func hotKeyIdentifiersRoundTrip() {
        var seen = Set<UInt32>()
        for action in ShortcutAction.allCases {
            let id = HotKeyCenter.identifier(for: action)
            #expect(seen.insert(id).inserted)
            #expect(HotKeyCenter.action(for: id) == action)
        }
        #expect(HotKeyCenter.action(for: 9999) == nil)
        #expect(HotKeyCenter.globalActions == [.openPanel])
    }

    @Test @MainActor func snapshotRegistry() {
        let scenes = SnapshotRegistry.all
        let names = scenes.map(\.name)
        #expect(Set(names).count == names.count)
        for required in ["panel-history", "panel-pinboard", "panel-empty", "panel-compact",
                         "cards-all-kinds", "panel-paused", "accessibility-prompt"] {
            #expect(names.contains(required), "Szene fehlt: \(required)")
        }
        let owners: Set<String> = ["core", "search", "pinboards", "edit", "preview", "settings", "import"]
        for scene in scenes { #expect(owners.contains(scene.owner)) }
        #expect(SnapshotRegistry.scene(named: "panel-history") != nil)
    }

    @Test func dragPasteboardIDsRoundTrip() {
        let ids = [ItemID(), ItemID()]
        let data = Data(ids.map(\.uuidString).joined(separator: "\n").utf8)
        #expect(DragPasteboard.itemIDs(from: data) == ids)
        #expect(DragPasteboard.itemIDs(from: Data("kaputt".utf8)).isEmpty)
    }
}
