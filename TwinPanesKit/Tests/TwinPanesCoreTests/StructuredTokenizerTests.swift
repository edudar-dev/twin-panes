import Foundation
import Testing

@testable import TwinPanesCore

@Suite struct StructuredTokenizerTests {
    private func slice(_ text: String, _ token: SyntaxToken) -> String {
        (text as NSString).substring(with: token.range)
    }

    private func assertValidTokens(_ tokens: [SyntaxToken], in text: String) {
        let utf16Count = text.utf16.count
        var previousEnd = 0
        for token in tokens {
            #expect(token.range.location >= previousEnd)
            #expect(token.range.length > 0)
            let end = NSMaxRange(token.range)
            #expect(end <= utf16Count)
            previousEnd = end
        }
    }

    @Test func jsonTokenizesRawWithoutReformatting() {
        let source = "{\"name\":\"Ada\",\"count\":42,\"active\":true,\"extra\":null}"
        let tokens = StructuredTokenizer.tokenize(source, format: .json)
        assertValidTokens(tokens, in: source)
        #expect(tokens.contains { $0.kind == .key && slice(source, $0) == "\"name\"" })
        #expect(tokens.contains { $0.kind == .string && slice(source, $0) == "\"Ada\"" })
        #expect(tokens.contains { $0.kind == .number && slice(source, $0) == "42" })
        #expect(tokens.contains { $0.kind == .keyword && slice(source, $0) == "true" })
        #expect(tokens.contains { $0.kind == .keyword && slice(source, $0) == "null" })
        #expect(tokens.contains { $0.kind == .punctuation && slice(source, $0) == "{" })
    }

    @Test func jsonTokenizesPartialInvalidInputBestEffort() {
        let source = "{\"key\": \"unterminated"
        let tokens = StructuredTokenizer.tokenize(source, format: .json)
        assertValidTokens(tokens, in: source)
        #expect(tokens.contains { $0.kind == .key && slice(source, $0) == "\"key\"" })
        #expect(tokens.contains { $0.kind == .string && slice(source, $0) == "\"unterminated" })
    }

    @Test func csvTokenizesHeadersAlternatingColumnsAndQuotedFields() {
        let source = "name,age,note\r\nAlice,30,\"hi, \"\"there\"\"\nline2\"\r\nBob,25,ok"
        let tokens = StructuredTokenizer.tokenize(source, format: .csv)
        assertValidTokens(tokens, in: source)
        let headers = tokens.filter { $0.kind == .header }.map { slice(source, $0) }
        #expect(headers == ["name", "age", "note"])
        let altCols = tokens.filter { $0.kind == .columnAlt }.map { slice(source, $0) }
        #expect(altCols == ["30", "25"])
        // Delimiter inside the quoted note must not be emitted as punctuation.
        let delims = tokens.filter { $0.kind == .punctuation }.map { slice(source, $0) }
        #expect(delims == [",", ",", ",", ",", ",", ","])
    }

    @Test func tsvTokenizesTabsHeadersAndAlternatingColumns() {
        let source = "col1\tcol2\tcol3\nval1\tval2\tval3\n"
        let tokens = StructuredTokenizer.tokenize(source, format: .tsv)
        assertValidTokens(tokens, in: source)
        let headers = tokens.filter { $0.kind == .header }.map { slice(source, $0) }
        #expect(headers == ["col1", "col2", "col3"])
        let altCols = tokens.filter { $0.kind == .columnAlt }.map { slice(source, $0) }
        #expect(altCols == ["val2"])
        let delims = tokens.filter { $0.kind == .punctuation }.map { slice(source, $0) }
        #expect(delims == ["\t", "\t", "\t", "\t"])
    }

    @Test func xmlAndPlistTokenizeTagsAttributesStringsAndComments() {
        let xml = "<!-- note -->\n<item id=\"1\">hello</item>\n"
        let xmlTokens = StructuredTokenizer.tokenize(xml, format: .xml)
        assertValidTokens(xmlTokens, in: xml)
        #expect(xmlTokens.contains { $0.kind == .comment })
        #expect(xmlTokens.contains { $0.kind == .tag && slice(xml, $0) == "item" })
        #expect(xmlTokens.contains { $0.kind == .attribute && slice(xml, $0) == "id" })
        #expect(xmlTokens.contains { $0.kind == .string && slice(xml, $0) == "\"1\"" })

        let plist = "<?xml version=\"1.0\"?>\n<plist version=\"1.0\"><dict/></plist>"
        let plistTokens = StructuredTokenizer.tokenize(plist, format: .plist)
        assertValidTokens(plistTokens, in: plist)
        #expect(plistTokens.contains { $0.kind == .tag && slice(plist, $0) == "plist" })
    }

    @Test func yamlTomlAndPropertiesTokenizeExpectedKinds() {
        let yaml = "# comment\nname: \"twin\"\ncount: 3\nenabled: true\n"
        let yamlTokens = StructuredTokenizer.tokenize(yaml, format: .yaml)
        assertValidTokens(yamlTokens, in: yaml)
        #expect(yamlTokens.contains { $0.kind == .comment })
        #expect(yamlTokens.contains { $0.kind == .key && slice(yaml, $0) == "name" })
        #expect(yamlTokens.contains { $0.kind == .string && slice(yaml, $0) == "\"twin\"" })
        #expect(yamlTokens.contains { $0.kind == .number && slice(yaml, $0) == "3" })
        #expect(yamlTokens.contains { $0.kind == .keyword && slice(yaml, $0) == "true" })

        let toml = "[server]\nhost = \"localhost\"\nport = 8080\n"
        let tomlTokens = StructuredTokenizer.tokenize(toml, format: .toml)
        assertValidTokens(tomlTokens, in: toml)
        #expect(tomlTokens.contains { $0.kind == .header && slice(toml, $0) == "[server]" })
        #expect(tomlTokens.contains { $0.kind == .key && slice(toml, $0) == "host" })
        #expect(tomlTokens.contains { $0.kind == .number && slice(toml, $0) == "8080" })

        let props = "# header\napp.name = Twin Panes\n"
        let propsTokens = StructuredTokenizer.tokenize(props, format: .properties)
        assertValidTokens(propsTokens, in: props)
        #expect(propsTokens.contains { $0.kind == .comment })
        #expect(propsTokens.contains { $0.kind == .key && slice(props, $0) == "app.name" })
        #expect(propsTokens.contains { $0.kind == .string && slice(props, $0) == "Twin Panes" })
    }

    @Test(arguments: StructuredFormat.allCases)
    func emptyInputReturnsNoTokens(format: StructuredFormat) {
        #expect(StructuredTokenizer.tokenize("", format: format).isEmpty)
    }
}
