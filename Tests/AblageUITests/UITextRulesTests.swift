import Foundation
import Testing
@testable import AblageUI

/// One word per concept and one typography rule for every user-visible text, including the CLI help.
/// Scans the string literals of all sources (comments excluded), so new texts follow the same rules.
///
/// - Ellipsis like macOS German: a no-break space before "…" (`"Einstellungen\u{A0}…"`, `"Import läuft\u{A0}…"`),
///   never directly after a word and never after a normal space.
/// - No dashes as punctuation (– —).
/// - Terms: "Eintrag" (not "Karte"), "HEX" (as in the colour preview), "Bedienungshilfen erlauben" for the
///   Accessibility button. "Ablage" alone is the app, "die Ablage" the bar that opens with ⇧⌘V.
@Suite("Texte: Regeln")
struct UITextRulesTests {
    struct Literal: CustomStringConvertible {
        var file: String
        var line: Int
        var text: String
        var description: String { "\(file):\(line): \(text)" }
    }

    static let sourcesRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources")

    /// String literal contents of all Swift sources, without comment lines. Multi-line literals count line by line.
    static func literals() throws -> [Literal] {
        let files = FileManager.default.enumerator(at: sourcesRoot, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        let quoted = try NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)
        var result: [Literal] = []
        for file in files {
            var inMultiline = false
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let name = file.lastPathComponent
                if trimmed.hasPrefix("\"\"\"") || trimmed.hasSuffix("\"\"\"") {
                    if trimmed.hasSuffix("\"\"\"") && !trimmed.hasPrefix("\"\"\"") { inMultiline = true; continue }
                    if trimmed.hasPrefix("\"\"\"") { inMultiline = false; continue }
                }
                if inMultiline {
                    result.append(Literal(file: name, line: index + 1, text: trimmed))
                    continue
                }
                if trimmed.hasPrefix("//") { continue }
                let code = line.range(of: " // ").map { String(line[..<$0.lowerBound]) } ?? line
                let range = NSRange(code.startIndex..., in: code)
                for match in quoted.matches(in: code, range: range) {
                    guard let inner = Range(match.range(at: 1), in: code) else { continue }
                    result.append(Literal(file: name, line: index + 1, text: String(code[inner])))
                }
            }
        }
        return result
    }

    @Test func scannerFindsTheSources() throws {
        let all = try Self.literals()
        #expect(all.count > 500)
        #expect(all.contains { $0.text == "Verlauf ist leer" })
        #expect(all.contains { $0.file == "LaunchOptions.swift" && $0.text.hasPrefix("Ablage: Zwischenablage-Verlauf") })
    }

    @Test func ellipsisWithNoBreakSpace() throws {
        let wrong = try Self.literals().filter { literal in
            literal.text.range(of: #"(\p{L}|[.!?)]| )…"#, options: .regularExpression) != nil
        }
        #expect(wrong.isEmpty, "use \\u{A0}… : \(wrong)")
    }

    @Test func noDashesAsPunctuation() throws {
        let wrong = try Self.literals().filter { $0.text.contains("–") || $0.text.contains("—") }
        #expect(wrong.isEmpty, "\(wrong)")
    }

    @Test func oneTermPerConcept() throws {
        let banned = [
            #"\bKarten?\b"#,             // "Eintrag"
            #"\bHex\b"#, #"\bHex-"#,      // "HEX"
            #"Zugriff erlauben"#,        // "Bedienungshilfen erlauben"
            #"^ ?Ablage öffnet sich"#,   // the bar is "die Ablage"
            #"vermutlich von einer anderen App"#,
        ]
        let literals = try Self.literals()
        for pattern in banned {
            let wrong = literals.filter { $0.text.range(of: pattern, options: .regularExpression) != nil }
            #expect(wrong.isEmpty, "\(pattern): \(wrong)")
        }
    }

    @Test func commandLineHelpFollowsTheRules() {
        #expect(!LaunchMode.usage.contains("–") && !LaunchMode.usage.contains("—"))
        #expect(LaunchMode.usage.hasPrefix("Ablage: Zwischenablage-Verlauf für macOS"))
        #expect(LaunchMode.usage.contains("Verlauf und Pinboards aus Paste importieren"))
    }
}
