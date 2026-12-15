import Foundation

/// Link and image URL classification for Markdown preview (D78, docs/spec/editors.md).
enum MarkdownResourcePolicy {
    enum LinkTarget: Equatable {
        case anchor(String)
        case external(String)
        case relative(String)
        case unsupported
    }

    enum ImageTarget: Equatable {
        case local(String)
        case placeholder(String)
    }

    static func classifyLink(_ raw: String) -> LinkTarget {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .unsupported }
        if trimmed.hasPrefix("#") { return .anchor(trimmed) }
        if trimmed.hasPrefix("//") { return .unsupported }
        if let scheme = schemePrefix(of: trimmed) {
            switch scheme {
            case "http", "https", "mailto": return .external(trimmed)
            default: return .unsupported
            }
        }
        let path = pathWithoutQueryAndFragment(trimmed)
        guard !path.isEmpty else { return .unsupported }
        let decoded = path.removingPercentEncoding ?? path
        if decoded.hasPrefix("/") { return .unsupported }
        return .relative(decoded)
    }

    static func classifyImage(_ raw: String) -> ImageTarget {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .placeholder("missing image path") }
        if trimmed.hasPrefix("//") { return .placeholder("remote image blocked") }
        if let scheme = schemePrefix(of: trimmed) {
            switch scheme {
            case "http", "https":
                let host = URL(string: trimmed)?.host ?? "remote host"
                return .placeholder("remote image blocked: \(host)")
            case "data":
                return .placeholder("data URI blocked")
            default:
                return .placeholder("\(scheme): image blocked")
            }
        }
        let stripped = pathWithoutQueryAndFragment(trimmed)
        guard !stripped.isEmpty else { return .placeholder("missing image path") }
        let decoded = stripped.removingPercentEncoding ?? stripped
        if decoded.hasPrefix("/") { return .placeholder("outside document folder") }
        let ext = URL(fileURLWithPath: decoded).pathExtension.lowercased()
        if ext == "svg" || ext == "svgz" { return .placeholder("SVG not supported") }
        return .local(decoded)
    }

    static func localImageURL(for relativePath: String) -> URL? {
        var components = URLComponents()
        components.scheme = "tp-md"
        components.host = "doc"
        components.queryItems = [URLQueryItem(name: "path", value: relativePath)]
        return components.url
    }

    static func relativeLinkURL(for target: String) -> URL? {
        var components = URLComponents()
        components.scheme = "tp-md"
        components.host = "link"
        components.queryItems = [URLQueryItem(name: "to", value: target)]
        return components.url
    }

    /// Cuts the raw target at the first `#` or `?` before any percent-decoding, so an encoded
    /// `%23` or `%3F` stays part of the file name.
    private static func pathWithoutQueryAndFragment(_ target: String) -> String {
        guard let cut = target.firstIndex(where: { $0 == "#" || $0 == "?" }) else { return target }
        return String(target[..<cut])
    }

    private static func schemePrefix(of target: String) -> String? {
        guard let colon = target.firstIndex(of: ":") else { return nil }
        let prefix = target[..<colon]
        guard let first = prefix.first, first.isASCII, first.isLetter else { return nil }
        let valid = prefix.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == ".")
        }
        return valid ? prefix.lowercased() : nil
    }
}
