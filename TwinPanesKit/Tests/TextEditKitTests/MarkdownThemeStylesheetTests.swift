import Foundation
import Testing
import TwinPanesCore

@testable import TextEditKit

/// The preview's stylesheet repeats each theme's palette, so it is checked against it.
@Suite struct MarkdownThemeStylesheetTests {
    @Test(arguments: AppTheme.allCases.filter { $0 != .system })
    func previewColorsMatchThePalette(theme: AppTheme) throws {
        let linkMinimum = 4.5
        let linkTextMinimum = 1.25
        let url = try #require(
            Bundle.module.url(forResource: "markdown-preview", withExtension: "css"))
        let css = try String(contentsOf: url, encoding: .utf8)
        let blocks = rules(for: ":root[data-tp-theme=\"\(theme.rawValue)\"]", in: css)
        let palette = try #require(theme.palette)
        try #require(blocks.count == 2, "a Light rule, then a Dark one")
        for (variables, surface) in zip(blocks, [palette.light, palette.dark]) {
            let expected = [
                "--bg": surface.background,
                "--fg": surface.text,
                "--muted": surface.secondaryText,
                "--selection-bg": surface.selection,
                "--selection-fg": surface.selectionText,
            ]
            for (name, color) in expected {
                #expect(variables[name] == color, "\(name)")
            }
            let link = try #require(variables["--link"])
            #expect(link.contrastRatio(with: surface.background) >= linkMinimum, "--link")
            // Links are not underlined, so only their color sets them apart.
            #expect(link.contrastRatio(with: surface.text) >= linkTextMinimum, "--link on text")
        }
    }

    /// The color variables of every rule with `selector`, in the order the rules appear.
    private func rules(for selector: String, in css: String) -> [[String: EditorRGBColor]] {
        css.components(separatedBy: selector + " {").dropFirst().map { rest in
            var variables: [String: EditorRGBColor] = [:]
            for declaration in rest.prefix(while: { $0 != "}" }).split(separator: ";") {
                let parts = declaration.split(separator: ":")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                guard parts.count == 2, parts[1].hasPrefix("#"),
                    let hex = UInt32(parts[1].dropFirst(), radix: 16)
                else { continue }
                variables[parts[0]] = EditorRGBColor(hex: hex)
            }
            return variables
        }
    }
}
