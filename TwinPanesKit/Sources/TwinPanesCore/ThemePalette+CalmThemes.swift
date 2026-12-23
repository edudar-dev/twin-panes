// The low-color themes for long sessions (D82). Paper is based on Flexoki; Graphite on
// Squirrelsong Light and Kanagawa Dragon; Harbor and Ledger are original.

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

    public static let graphite = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x3E3D40),
            secondaryText: EditorRGBColor(hex: 0x6A666E),
            background: EditorRGBColor(hex: 0xFDFDFE),
            alternateBackground: EditorRGBColor(hex: 0xF7F6F9),
            gutterText: EditorRGBColor(hex: 0x6B676F),
            gutterBackground: EditorRGBColor(hex: 0xF0EFF2),
            accent: EditorRGBColor(hex: 0x4B7B97),
            selection: EditorRGBColor(hex: 0xD4DFE8),
            selectionText: EditorRGBColor(hex: 0x3E3D40),
            unfocusedSelection: EditorRGBColor(hex: 0xE3EBF1),
            modifiedBytes: EditorRGBColor(hex: 0xA55A37),
            findHighlight: EditorRGBColor(hex: 0xF0D17D),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x2B5172),
                string: EditorRGBColor(hex: 0x365010),
                number: EditorRGBColor(hex: 0x7D533E),
                keyword: EditorRGBColor(hex: 0x835E9A),
                tag: EditorRGBColor(hex: 0x328164),
                comment: EditorRGBColor(hex: 0x6B676F),
                header: EditorRGBColor(hex: 0x3E3D40)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xC5C9C5),
            secondaryText: EditorRGBColor(hex: 0x9E9B93),
            background: EditorRGBColor(hex: 0x1D1D1F),
            alternateBackground: EditorRGBColor(hex: 0x232325),
            gutterText: EditorRGBColor(hex: 0x9E9B93),
            gutterBackground: EditorRGBColor(hex: 0x28282A),
            accent: EditorRGBColor(hex: 0x8BA4B0),
            selection: EditorRGBColor(hex: 0x323840),
            selectionText: EditorRGBColor(hex: 0xC5C9C5),
            unfocusedSelection: EditorRGBColor(hex: 0x2C2E34),
            modifiedBytes: EditorRGBColor(hex: 0xD68762),
            findHighlight: EditorRGBColor(hex: 0xD9BB66),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x7697AE),
                string: EditorRGBColor(hex: 0x9CB79D),
                number: EditorRGBColor(hex: 0xB98D77),
                keyword: EditorRGBColor(hex: 0xC5B4D5),
                tag: EditorRGBColor(hex: 0x80B2AC),
                comment: EditorRGBColor(hex: 0x9E9B93),
                header: EditorRGBColor(hex: 0xC5C9C5)
            )
        )
    )

    public static let harbor = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x32363A),
            secondaryText: EditorRGBColor(hex: 0x5C6269),
            background: EditorRGBColor(hex: 0xF6F9FD),
            alternateBackground: EditorRGBColor(hex: 0xF0F4F9),
            gutterText: EditorRGBColor(hex: 0x61686E),
            gutterBackground: EditorRGBColor(hex: 0xE8EDF3),
            accent: EditorRGBColor(hex: 0x8E631D),
            selection: EditorRGBColor(hex: 0xC8DBF0),
            selectionText: EditorRGBColor(hex: 0x32363A),
            unfocusedSelection: EditorRGBColor(hex: 0xDEE4E9),
            modifiedBytes: EditorRGBColor(hex: 0x926209),
            findHighlight: EditorRGBColor(hex: 0xF0D17D),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x41769A),
                string: EditorRGBColor(hex: 0x5E4401),
                number: EditorRGBColor(hex: 0x93644E),
                keyword: EditorRGBColor(hex: 0x4E4A85),
                tag: EditorRGBColor(hex: 0x05515D),
                comment: EditorRGBColor(hex: 0x636971),
                header: EditorRGBColor(hex: 0x32363A)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xCBD5DF),
            secondaryText: EditorRGBColor(hex: 0x8E9DAC),
            background: EditorRGBColor(hex: 0x151C24),
            alternateBackground: EditorRGBColor(hex: 0x1A2128),
            gutterText: EditorRGBColor(hex: 0x8492A2),
            gutterBackground: EditorRGBColor(hex: 0x1F262E),
            accent: EditorRGBColor(hex: 0xBE914F),
            selection: EditorRGBColor(hex: 0x2F3F4F),
            selectionText: EditorRGBColor(hex: 0xCBD5DF),
            unfocusedSelection: EditorRGBColor(hex: 0x29333C),
            modifiedBytes: EditorRGBColor(hex: 0xC29045),
            findHighlight: EditorRGBColor(hex: 0xD9BB66),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0xAAC6F0),
                string: EditorRGBColor(hex: 0xD0C290),
                number: EditorRGBColor(hex: 0xCA966E),
                keyword: EditorRGBColor(hex: 0x889CDA),
                tag: EditorRGBColor(hex: 0x5ABDC3),
                comment: EditorRGBColor(hex: 0x7F90A1),
                header: EditorRGBColor(hex: 0xCBD5DF)
            )
        )
    )

    public static let ledger = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x353537),
            secondaryText: EditorRGBColor(hex: 0x606265),
            background: EditorRGBColor(hex: 0xF8F9FA),
            alternateBackground: EditorRGBColor(hex: 0xF3F4F6),
            gutterText: EditorRGBColor(hex: 0x66676A),
            gutterBackground: EditorRGBColor(hex: 0xEBEDEF),
            accent: EditorRGBColor(hex: 0x426DA5),
            selection: EditorRGBColor(hex: 0xCADBF1),
            selectionText: EditorRGBColor(hex: 0x353537),
            unfocusedSelection: EditorRGBColor(hex: 0xE2E3E5),
            modifiedBytes: EditorRGBColor(hex: 0xA25834),
            findHighlight: EditorRGBColor(hex: 0xF0D17D),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x353537),
                string: EditorRGBColor(hex: 0x315D92),
                number: EditorRGBColor(hex: 0x975A2D),
                keyword: EditorRGBColor(hex: 0x353537),
                tag: EditorRGBColor(hex: 0x606265),
                comment: EditorRGBColor(hex: 0x68696D),
                header: EditorRGBColor(hex: 0x353537)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xD3D4D7),
            secondaryText: EditorRGBColor(hex: 0x999B9F),
            background: EditorRGBColor(hex: 0x1B1C1E),
            alternateBackground: EditorRGBColor(hex: 0x1F2022),
            gutterText: EditorRGBColor(hex: 0x8E9095),
            gutterBackground: EditorRGBColor(hex: 0x242527),
            accent: EditorRGBColor(hex: 0x6E9CD6),
            selection: EditorRGBColor(hex: 0x313E4F),
            selectionText: EditorRGBColor(hex: 0xD3D4D7),
            unfocusedSelection: EditorRGBColor(hex: 0x303234),
            modifiedBytes: EditorRGBColor(hex: 0xD58661),
            findHighlight: EditorRGBColor(hex: 0xD9BB66),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0xD3D4D7),
                string: EditorRGBColor(hex: 0x82B0EC),
                number: EditorRGBColor(hex: 0xE6A375),
                keyword: EditorRGBColor(hex: 0xD3D4D7),
                tag: EditorRGBColor(hex: 0x95979B),
                comment: EditorRGBColor(hex: 0x8C8E93),
                header: EditorRGBColor(hex: 0xD3D4D7)
            )
        )
    )
}
