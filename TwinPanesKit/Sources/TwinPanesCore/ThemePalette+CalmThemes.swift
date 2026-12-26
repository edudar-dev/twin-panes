// The low-color themes for long sessions (D82). Paper is based on Flexoki; Graphite on
// Squirrelsong Light and Kanagawa Dragon; Indigo on Rosé Pine Moon; Harbor, Ledger, Lichen
// and Kiln are original.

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
            // The key color: an orange tint under a modified byte was too close to the warm
            // gray selection (#281).
            modifiedBytes: EditorRGBColor(hex: 0x3077AA),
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

    public static let lichen = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x323732),
            secondaryText: EditorRGBColor(hex: 0x5B655B),
            background: EditorRGBColor(hex: 0xF6FBF6),
            alternateBackground: EditorRGBColor(hex: 0xEFF6EF),
            gutterText: EditorRGBColor(hex: 0x616A61),
            gutterBackground: EditorRGBColor(hex: 0xE7F0E7),
            accent: EditorRGBColor(hex: 0x277A55),
            selection: EditorRGBColor(hex: 0xC6E1D1),
            selectionText: EditorRGBColor(hex: 0x323732),
            unfocusedSelection: EditorRGBColor(hex: 0xDDE6DD),
            modifiedBytes: EditorRGBColor(hex: 0xA35835),
            findHighlight: EditorRGBColor(hex: 0xF0D17D),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x377687),
                string: EditorRGBColor(hex: 0x3E5220),
                number: EditorRGBColor(hex: 0x8B664F),
                keyword: EditorRGBColor(hex: 0x716221),
                tag: EditorRGBColor(hex: 0x0B5941),
                comment: EditorRGBColor(hex: 0x626C61),
                header: EditorRGBColor(hex: 0x323732)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xCFD7CE),
            secondaryText: EditorRGBColor(hex: 0x929E92),
            background: EditorRGBColor(hex: 0x181E18),
            alternateBackground: EditorRGBColor(hex: 0x1C221C),
            gutterText: EditorRGBColor(hex: 0x889487),
            gutterBackground: EditorRGBColor(hex: 0x212721),
            accent: EditorRGBColor(hex: 0x5AA981),
            selection: EditorRGBColor(hex: 0x2D4337),
            selectionText: EditorRGBColor(hex: 0xCFD7CE),
            unfocusedSelection: EditorRGBColor(hex: 0x2C342C),
            modifiedBytes: EditorRGBColor(hex: 0xD68662),
            findHighlight: EditorRGBColor(hex: 0xD9BB66),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x90D1D9),
                string: EditorRGBColor(hex: 0x9FB58C),
                number: EditorRGBColor(hex: 0xC29167),
                keyword: EditorRGBColor(hex: 0xDACB9A),
                tag: EditorRGBColor(hex: 0x6EA79F),
                comment: EditorRGBColor(hex: 0x859284),
                header: EditorRGBColor(hex: 0xCFD7CE)
            )
        )
    )

    public static let kiln = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x3A3431),
            secondaryText: EditorRGBColor(hex: 0x6A605A),
            background: EditorRGBColor(hex: 0xFDF8F5),
            alternateBackground: EditorRGBColor(hex: 0xF9F2EE),
            gutterText: EditorRGBColor(hex: 0x6F655F),
            gutterBackground: EditorRGBColor(hex: 0xF4EBE5),
            accent: EditorRGBColor(hex: 0x9F593E),
            selection: EditorRGBColor(hex: 0xEED2C7),
            selectionText: EditorRGBColor(hex: 0x3A3431),
            unfocusedSelection: EditorRGBColor(hex: 0xEAE1DC),
            // The key color: Kiln's warm clay tint under a modified byte read as the
            // selection (#275). Dark does the same.
            modifiedBytes: EditorRGBColor(hex: 0x396888),
            findHighlight: EditorRGBColor(hex: 0xF0D17D),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x396888),
                string: EditorRGBColor(hex: 0x04534E),
                number: EditorRGBColor(hex: 0x864A32),
                keyword: EditorRGBColor(hex: 0x7C5268),
                tag: EditorRGBColor(hex: 0x5A4505),
                comment: EditorRGBColor(hex: 0x726760),
                header: EditorRGBColor(hex: 0x3A3431)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xDAD3CE),
            secondaryText: EditorRGBColor(hex: 0xA39992),
            background: EditorRGBColor(hex: 0x201B17),
            alternateBackground: EditorRGBColor(hex: 0x241F1B),
            gutterText: EditorRGBColor(hex: 0x998E87),
            gutterBackground: EditorRGBColor(hex: 0x292421),
            accent: EditorRGBColor(hex: 0xD1876A),
            selection: EditorRGBColor(hex: 0x4D372F),
            selectionText: EditorRGBColor(hex: 0xDAD3CE),
            unfocusedSelection: EditorRGBColor(hex: 0x37302C),
            modifiedBytes: EditorRGBColor(hex: 0x97CDF1),
            findHighlight: EditorRGBColor(hex: 0xD9BB66),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x97CDF1),
                string: EditorRGBColor(hex: 0x6BB0A3),
                number: EditorRGBColor(hex: 0xF3C4AA),
                keyword: EditorRGBColor(hex: 0xD1A4CA),
                tag: EditorRGBColor(hex: 0xC0BB77),
                comment: EditorRGBColor(hex: 0x978C84),
                header: EditorRGBColor(hex: 0xDAD3CE)
            )
        )
    )

    public static let indigo = ThemePalette(
        light: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0x303545),
            secondaryText: EditorRGBColor(hex: 0x5B6072),
            background: EditorRGBColor(hex: 0xF7F8FE),
            alternateBackground: EditorRGBColor(hex: 0xF0F2FC),
            gutterText: EditorRGBColor(hex: 0x5F6376),
            gutterBackground: EditorRGBColor(hex: 0xE6EAF8),
            accent: EditorRGBColor(hex: 0xAA5C36),
            secondaryAccent: EditorRGBColor(hex: 0x525FAA),
            hairline: EditorRGBColor(hex: 0xCDD2E4),
            elevated: EditorRGBColor(hex: 0xFDFDFD),
            selection: EditorRGBColor(hex: 0xEBDFDE),
            selectionText: EditorRGBColor(hex: 0x303545),
            unfocusedSelection: EditorRGBColor(hex: 0xE0E3F2),
            // The string color: the active selection is the orange accent's own tint, so a
            // byte tinted orange read as selected, as in Kiln (#275). Dark does the same.
            modifiedBytes: EditorRGBColor(hex: 0x0C594E),
            findHighlight: EditorRGBColor(hex: 0xF0D17D),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x4E6AA5),
                string: EditorRGBColor(hex: 0x0C594E),
                number: EditorRGBColor(hex: 0x694328),
                keyword: EditorRGBColor(hex: 0x5F3F6C),
                tag: EditorRGBColor(hex: 0x876B2A),
                comment: EditorRGBColor(hex: 0x62687E),
                header: EditorRGBColor(hex: 0x303545)
            )
        ),
        dark: ThemeSurfaceColors(
            text: EditorRGBColor(hex: 0xDADEEA),
            secondaryText: EditorRGBColor(hex: 0xA0A6BA),
            background: EditorRGBColor(hex: 0x1E2338),
            alternateBackground: EditorRGBColor(hex: 0x23283D),
            gutterText: EditorRGBColor(hex: 0x9096A9),
            gutterBackground: EditorRGBColor(hex: 0x191D31),
            accent: EditorRGBColor(hex: 0xE9956E),
            secondaryAccent: EditorRGBColor(hex: 0x96A8F8),
            hairline: EditorRGBColor(hex: 0x383F5D),
            elevated: EditorRGBColor(hex: 0x282D45),
            selection: EditorRGBColor(hex: 0x433842),
            selectionText: EditorRGBColor(hex: 0xDADEEA),
            unfocusedSelection: EditorRGBColor(hex: 0x303755),
            modifiedBytes: EditorRGBColor(hex: 0x63CDBD),
            findHighlight: EditorRGBColor(hex: 0xD9BB66),
            syntax: ThemeSyntaxColors(
                key: EditorRGBColor(hex: 0x8AA3E2),
                string: EditorRGBColor(hex: 0x63CDBD),
                number: EditorRGBColor(hex: 0xD8A594),
                keyword: EditorRGBColor(hex: 0xE1C9FE),
                tag: EditorRGBColor(hex: 0xBBB468),
                comment: EditorRGBColor(hex: 0x8F95AC),
                header: EditorRGBColor(hex: 0xDADEEA)
            )
        )
    )
}
