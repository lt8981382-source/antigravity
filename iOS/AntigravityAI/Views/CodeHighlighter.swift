import SwiftUI

/// Lightweight regex-based syntax highlighter for Swift, JS/TS, Python, JSON, and Markdown.
enum CodeHighlighter {
    static func highlight(_ code: String, filename: String) -> AttributedString {
        var attr = AttributedString(code)
        attr.foregroundColor = Theme.text

        let ext = (filename as NSString).pathExtension.lowercased()
        let keywords: [String]
        switch ext {
        case "swift":
            keywords = ["import", "struct", "class", "enum", "protocol", "extension", "func", "var", "let", "if", "else", "guard", "return", "for", "while", "switch", "case", "default", "break", "continue", "public", "private", "internal", "fileprivate", "static", "final", "async", "await", "throws", "try", "catch", "true", "false", "nil", "self", "init"]
        case "js", "ts", "jsx", "tsx", "mjs":
            keywords = ["import", "export", "from", "const", "let", "var", "function", "async", "await", "return", "if", "else", "for", "while", "switch", "case", "break", "class", "extends", "new", "try", "catch", "throw", "true", "false", "null", "undefined", "typeof"]
        case "py":
            keywords = ["import", "from", "def", "class", "return", "if", "elif", "else", "for", "while", "try", "except", "with", "as", "pass", "break", "continue", "True", "False", "None", "and", "or", "not", "in", "is", "async", "await"]
        default:
            keywords = ["true", "false", "null"]
        }

        // Numbers
        applyRegex(#"\b\d+(\.\d+)?\b"#, color: Theme.warning, to: &attr, in: code)
        // Keywords
        if !keywords.isEmpty {
            let pattern = #"\b("# + keywords.joined(separator: "|") + #")\b"#
            applyRegex(pattern, color: Theme.purpleBright, to: &attr, in: code)
        }
        // Strings
        applyRegex(#""([^"\\]|\\.)*"|'([^'\\]|\\.)*'"#, color: Theme.success, to: &attr, in: code)
        // Comments
        applyRegex(#"//.*$|#.*$"#, color: Theme.textTertiary, options: [.anchorsMatchLines], to: &attr, in: code)

        return attr
    }

    private static func applyRegex(
        _ pattern: String,
        color: Color,
        options: NSRegularExpression.Options = [],
        to attr: inout AttributedString,
        in source: String
    ) {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
        let nsRange = NSRange(source.startIndex..<source.endIndex, in: source)
        for match in regex.matches(in: source, range: nsRange) {
            guard let range = Range(match.range, in: source),
                  let lower = AttributedString.Index(range.lowerBound, within: attr),
                  let upper = AttributedString.Index(range.upperBound, within: attr) else {
                continue
            }
            attr[lower..<upper].foregroundColor = color
        }
    }
}
