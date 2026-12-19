import Foundation

/// Search text only. The corpus, quotes and annotation offsets stay original.
public enum SearchSpelling {
    public static let version = SearchSpellingData.version
    public static let indexMatch = SearchSpellingData.variants.keys.sorted().map { "\"\($0)\"" }.joined(separator: " OR ")
    public static func word(_ value: String) -> String {
        SearchSpellingData.variants[value.lowercased()] ?? value
    }

    public static func variantWords(_ text: String) -> String {
        let string = text as NSString
        let words = pattern.matches(in: text, range: NSRange(location: 0, length: string.length))
            .compactMap { SearchSpellingData.variants[string.substring(with: $0.range).lowercased()] }
        return Set(words).sorted().joined(separator: " ")
    }

    public static func variantMatch(_ expression: String) -> String? {
        let words = expression.lowercased().split { !("a"..."z").contains($0) }.map(String.init)
        let reserved: Set<String> = ["or", "and", "not", "near", "content", "title"]
        let terms = Set(words.filter { term in
            !reserved.contains(term) && SearchSpellingData.variants.values.contains { $0.hasPrefix(term) }
        }).sorted()
        guard !terms.isEmpty else { return nil }
        let variants = terms.map { "\"\($0)\"*" }.joined(separator: " OR ")
        return "({content title} : (\(expression))) AND variants : (\(variants))"
    }

    private static let pattern = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{M}\\p{N}_])(?:" + SearchSpellingData.variants.keys.sorted()
            .map(NSRegularExpression.escapedPattern).joined(separator: "|") + ")(?![\\p{L}\\p{M}\\p{N}_])",
        options: [.caseInsensitive])

    public static func normalize(_ text: String) -> String {
        let string = text as NSString
        let matches = pattern.matches(in: text, range: NSRange(location: 0, length: string.length))
        guard !matches.isEmpty else { return text }
        var result = ""
        var end = 0
        for match in matches {
            result += string.substring(with: NSRange(location: end, length: match.range.location - end))
            let original = string.substring(with: match.range)
            let modern = word(original)
            if original.uppercased() == original { result += modern.uppercased() }
            else if original.first?.isUppercase == true { result += modern.prefix(1).uppercased() + modern.dropFirst() }
            else { result += modern }
            end = NSMaxRange(match.range)
        }
        return result + string.substring(from: end)
    }
}
