import Foundation

/// Unified tokenize-only entry point for structured formats in editable Text mode
/// (docs/spec/editors.md#editable-text-mode).
public enum StructuredTokenizer {
    /// Tokenizes raw `text` for `format` into sorted, non-overlapping UTF-16 `NSRange`
    /// syntax tokens without modifying the text.
    public static func tokenize(_ text: String, format: StructuredFormat) -> [SyntaxToken] {
        switch format {
        case .json: JSONFormatter.tokenize(text)
        case .xml, .plist: XMLFormatter.tokenize(text)
        case .yaml: YAMLTokenizer.tokenize(text)
        case .toml: TOMLTokenizer.tokenize(text)
        case .csv: DelimitedFormatter.tokenize(text, delimiter: ",")
        case .tsv: DelimitedFormatter.tokenize(text, delimiter: "\t")
        case .properties: PropertiesTokenizer.tokenize(text)
        }
    }
}
