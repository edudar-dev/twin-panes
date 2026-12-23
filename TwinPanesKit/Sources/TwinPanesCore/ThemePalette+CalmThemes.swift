// The low-color themes for long sessions (D82). Paper is based on Flexoki.

extension ThemePalette {
    public static let paper = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x282726),
            secondaryText: EditorRGBColor(hex: 0x686762),
            background: EditorRGBColor(hex: 0xFFFCF0),
            alternateBackground: EditorRGBColor(hex: 0xF7F4E9),
            gutterText: EditorRGBColor(hex: 0x6A6964),
            gutterBackground: EditorRGBColor(hex: 0xF2F0E5),
            accent: EditorRGBColor(hex: 0x205EA6),
            selection: EditorRGBColor(hex: 0xDFDCCE),
            selectionText: EditorRGBColor(hex: 0x282726),
            unfocusedSelection: EditorRGBColor(hex: 0xEBE9DD),
            modifiedBytes: EditorRGBColor(hex: 0xA45936),
            findHighlight: EditorRGBColor(hex: 0xF0D17D),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x3077AA),
                string: EditorRGBColor(hex: 0x015349),
                number: EditorRGBColor(hex: 0x773E17),
                keyword: EditorRGBColor(hex: 0x503C7E),
                tag: EditorRGBColor(hex: 0x5D7705),
                comment: EditorRGBColor(hex: 0x6E6D68),
                header: EditorRGBColor(hex: 0x282726)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xCECDC3),
            secondaryText: EditorRGBColor(hex: 0x9F9D96),
            background: EditorRGBColor(hex: 0x1C1B1A),
            alternateBackground: EditorRGBColor(hex: 0x222120),
            gutterText: EditorRGBColor(hex: 0x9F9D96),
            gutterBackground: EditorRGBColor(hex: 0x282726),
            accent: EditorRGBColor(hex: 0x4385BE),
            selection: EditorRGBColor(hex: 0x3C3A38),
            selectionText: EditorRGBColor(hex: 0xCECDC3),
            unfocusedSelection: EditorRGBColor(hex: 0x32302F),
            modifiedBytes: EditorRGBColor(hex: 0xD48561),
            findHighlight: EditorRGBColor(hex: 0xD9BB66),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x7299CB),
                string: EditorRGBColor(hex: 0x41BBB6),
                number: EditorRGBColor(hex: 0xDF886B),
                keyword: EditorRGBColor(hex: 0xB9ABFF),
                tag: EditorRGBColor(hex: 0xAECC68),
                comment: EditorRGBColor(hex: 0x9F9D96),
                header: EditorRGBColor(hex: 0xCECDC3)
            )
        )
    )
}
