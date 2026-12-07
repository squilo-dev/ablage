import AblageCore
import AppKit

/// Snapshot scenes of the search. Names start with "search-".
extension SnapshotRegistry {
    static let searchScenes: [SnapshotScene] = [
        // Type token plus a word: matches highlighted in plain and rich text, results from history and pinboards.
        SnapshotScene(name: "search-tokens", owner: "search", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.search.activate()
            model.search.tokens = [.kind(.text)]
            model.search.text = "freitag"
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // "Mail" accepted as a token, "te" typed: type and app suggestions below the field.
        SnapshotScene(name: "search-suggestions", owner: "search", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.search.activate()
            model.search.text = "mail"
            if let mail = model.search.suggestions.first { model.search.accept(mail) }
            model.search.text += "te"
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // Second suggestion chosen with ↓ in the compact layout.
        SnapshotScene(name: "search-suggestions-compact", owner: "search", size: panelSize(170)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.search.activate()
            model.search.text = "di"
            _ = model.search.handle(.down)
            _ = model.search.handle(.down)
            return env.desktop(model: model, size: panelSize(170), panelHeight: 170)
        },
        // Filter browser with two filters set and one entry chosen by keyboard.
        SnapshotScene(name: "search-filter-browser", owner: "search", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.search.activate()
            model.search.toggle(.kind(.link))
            model.search.toggle(.pinboard(try fixture.pinboard("Uni"), name: "Uni"))
            model.search.find()
            _ = model.search.handle(.down)
            _ = model.search.handle(.down)
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        SnapshotScene(name: "search-no-results", owner: "search", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.search.beginTyping("qxzv")
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // Typo ("umstaz") found through typo tolerance; the match in the image text is shown on the image card.
        SnapshotScene(name: "search-typo-ocr", owner: "search", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            try context.store.setOCRText("Umsatz Q4\nNord 42 %\nSüd 31 %\nWest 18 %\nOst 9 %", for: try fixture.item("chart"))
            try context.store.setOCRText("", for: try fixture.item("photo"))
            let model = env.makePanel(context: context)
            model.search.beginTyping("umstaz")
            model.search.focusResults()
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // File names found: the single file shows the match in its footer, the card with three files below its icons.
        SnapshotScene(name: "search-file-names", owner: "search", size: panelSize(300)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.search.beginTyping("rechnung")
            model.search.leaveField()
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
        // Compact layout has no footer: every file card shows the matching name.
        SnapshotScene(name: "search-file-names-compact", owner: "search", size: panelSize(170)) { env in
            let (context, _) = try await env.makeContext()
            let model = env.makePanel(context: context)
            model.search.beginTyping("rechnung")
            model.search.leaveField()
            return env.desktop(model: model, size: panelSize(170), panelHeight: 170)
        },
        // Three tokens widen the field; with many pinboards the tabs scroll instead of running under the field.
        SnapshotScene(name: "search-tokens-many-pinboards", owner: "search", size: panelSize(300)) { env in
            let (context, fixture) = try await env.makeContext()
            let boards: KeyValuePairs<String, PinboardColor> = [
                "Reise": .purple, "Code": .teal, "Rezepte": .pink, "Bewerbungen": .red, "Masterarbeit": .yellow,
                "Steuer 2026": .gray, "Wohnung": .green, "Geschenkideen": .orange, "Lesen": .blue,
            ]
            for (name, color) in boards { try context.store.createPinboard(name: name, color: color) }
            let model = env.makePanel(context: context)
            model.search.activate()
            model.search.toggle(.kind(.link))
            model.search.toggle(.pinboard(try fixture.pinboard("Uni"), name: "Uni"))
            model.search.toggle(.date(.thisWeek))
            return env.desktop(model: model, size: panelSize(300), panelHeight: 300)
        },
    ]
}
