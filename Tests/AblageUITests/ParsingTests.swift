import Foundation
import Testing
@testable import AblageCore
@testable import AblageUI

@Suite("URL scheme and command line")
struct ParsingTests {
    private func url(_ string: String) -> URLCommand? {
        URL(string: string).flatMap(URLCommand.init(url:))
    }

    @Test func urlCommands() {
        #expect(url("ablage://show") == .show(nil))
        #expect(url("ablage://open") == .show(nil))
        #expect(url("ablage:show") == .show(nil))
        #expect(url("ablage://show?list=history") == .show(.history))
        #expect(url("ablage://show?list=Verlauf") == .show(.history))
        #expect(url("ablage://show?list=Arbeit") == .show(.pinboard(name: "Arbeit")))
        #expect(url("ablage://show?list=Mein%20Board") == .show(.pinboard(name: "Mein Board")))
        #expect(url("ablage://hide") == .hide)
        #expect(url("ablage://search?q=Rechnung%202026") == .search("Rechnung 2026"))
        #expect(url("ablage://search") == .search(""))
        #expect(url("ablage://settings") == .settings(nil))
        #expect(url("ablage://settings?tab=datenschutz") == .settings(.privacy))
        #expect(url("ablage://SHOW") == .show(nil))
        #expect(url("ablage://unbekannt") == nil)
        #expect(url("https://show") == nil)
    }

    @Test @MainActor func listSelectorResolvesPinboardsCaseInsensitively() throws {
        let (context, dir) = try makeContext()
        let board = try context.store.createPinboard(name: "Universität", color: .green)
        #expect(URLCommand.ListSelector.pinboard(name: "universitat").resolve(in: context.store) == .pinboard(board.id))
        #expect(URLCommand.ListSelector.pinboard(name: "Fehlt").resolve(in: context.store) == nil)
        #expect(URLCommand.ListSelector.history.resolve(in: context.store) == .history)
        _ = dir
    }

    @Test func launchModes() {
        #expect(LaunchMode.parse(["Ablage"]) == .app)
        #expect(LaunchMode.parse(["Ablage", "-psn_0_12345"]) == .app)
        #expect(LaunchMode.parse(["Ablage", "-NSDocumentRevisionsDebugMode", "YES"]) == .app)
        #expect(LaunchMode.parse(["Ablage", "--help"]) == .help)
        #expect(LaunchMode.parse(["Ablage", "--list-scenes"]) == .listScenes)
        #expect(LaunchMode.parse(["Ablage", "--snapshot", "/tmp/x"])
            == .snapshot(directory: "/tmp/x", scene: nil, appearances: [.light, .dark]))
        #expect(LaunchMode.parse(["Ablage", "--snapshot", "/tmp/x", "--scene", "panel-history", "--appearance", "dark"])
            == .snapshot(directory: "/tmp/x", scene: "panel-history", appearances: [.dark]))
        #expect(LaunchMode.parse(["Ablage", "--import-paste", "/p/db.sqlite"]) == .importPaste(path: "/p/db.sqlite", dryRun: false))
        #expect(LaunchMode.parse(["Ablage", "--import-paste", "/p/db.sqlite", "--dry-run"]) == .importPaste(path: "/p/db.sqlite", dryRun: true))
        if case .invalid = LaunchMode.parse(["Ablage", "--snapshot"]) {} else { Issue.record("--snapshot ohne Ordner") }
        if case .invalid = LaunchMode.parse(["Ablage", "--snapshot", "/x", "--scene"]) {} else { Issue.record("--scene ohne Namen") }
        if case .invalid = LaunchMode.parse(["Ablage", "--snapshot", "/x", "--appearance", "sepia"]) {} else { Issue.record("Darstellung") }
        if case .invalid = LaunchMode.parse(["Ablage", "--import-paste"]) {} else { Issue.record("--import-paste ohne Pfad") }
        if case .invalid = LaunchMode.parse(["Ablage", "--frobnicate"]) {} else { Issue.record("unbekannte Option") }
    }

    @Test func settingsTabURLValues() {
        for tab in SettingsTab.allCases {
            #expect(SettingsTab(urlValue: tab.rawValue) == tab)
        }
        #expect(SettingsTab(urlValue: "Tastenkürzel") == .shortcuts)
        #expect(SettingsTab(urlValue: "gibtsnicht") == nil)
    }
}
