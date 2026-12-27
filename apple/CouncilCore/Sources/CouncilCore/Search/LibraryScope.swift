// Port of lib/src/services/search/library_scope.dart.

import Foundation

/// One author or one work that Search and Ask can be kept inside.
///
/// Chosen by the reader, unlike `RecognisedEntities`, which is what a
/// question happened to name. That difference decides how retrieval treats
/// it: a recognised scope that finds too little falls back to the whole
/// library, because the reader may not have meant it as a limit; a chosen
/// one never does, because "only Calvin" that quietly answers from Aquinas
/// when Calvin is thin is the very thing the reader asked to avoid.
public struct LibraryScope: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        case author
        case work
    }

    public let kind: Kind
    /// The author's name, or the work's title: what the control shows.
    public let name: String
    /// The work's author, for a work; nil for an author.
    public let author: String?
    /// The works it admits, in shelf order. Never empty.
    public let sourceIds: [Int]

    public init(kind: Kind, name: String, author: String? = nil, sourceIds: [Int]) {
        self.kind = kind
        self.name = name
        self.author = author
        self.sourceIds = sourceIds
    }

    /// Stable across launches and content changes for the same author or
    /// work: `author:<name>` or `work:<source id>`.
    public var id: String {
        switch kind {
        case .author: "author:\(name)"
        case .work: "work:\(sourceIds.first ?? -1)"
        }
    }

    /// How many works it admits.
    public var workCount: Int { sourceIds.count }

    /// One work.
    public static func work(_ source: ShelfSource) -> LibraryScope {
        LibraryScope(kind: .work, name: source.title, author: Self.authorName(source.author),
                     sourceIds: [source.id])
    }

    /// Every work on `shelf` by `author`, or nil when there are none (the
    /// pack holding them was removed).
    public static func author(_ author: String, in shelf: [ShelfSource]) -> LibraryScope? {
        let name = DartText.trimmed(author)
        let ids = shelf.filter { Self.authorName($0.author).map { DartText.equal($0, name) } ?? false }.map(\.id)
        return ids.isEmpty ? nil : LibraryScope(kind: .author, name: name, sourceIds: ids)
    }

    /// Every author on `shelf` with at least one work, by name.
    ///
    /// The placeholder authors the corpus uses for collections (Miscellaneous,
    /// Apocrypha) are left out, as `EntityRecogniser` leaves them out: they
    /// gather unrelated works, and "only Miscellaneous" scopes nothing a
    /// reader would choose.
    public static func authors(in shelf: [ShelfSource]) -> [LibraryScope] {
        var order: [String] = []
        var ids: [ExactString: [Int]] = [:]
        for source in shelf {
            guard let name = authorName(source.author) else { continue }
            let key = ExactString(name)
            if ids[key] == nil { order.append(name) }
            ids[key, default: []].append(source.id)
        }
        return order
            .sorted { precedes((sortKey($0), $0), (sortKey($1), $1)) }
            .map { LibraryScope(kind: .author, name: $0, sourceIds: ids[ExactString($0)]!) }
    }

    /// Every work on `shelf`, by title.
    public static func works(in shelf: [ShelfSource]) -> [LibraryScope] {
        shelf
            .sorted { a, b in
                let (ka, kb) = (sortKey(a.title), sortKey(b.title))
                if ka.utf16.elementsEqual(kb.utf16) { return a.id < b.id }
                return ka.utf16.lexicographicallyPrecedes(kb.utf16)
            }
            .map(work)
    }

    /// The same scope against a shelf that may have changed: an author's
    /// works re-read (a pack added or removed), a work dropped if it is gone.
    public func refreshed(in shelf: [ShelfSource]) -> LibraryScope? {
        switch kind {
        case .author:
            return Self.author(name, in: shelf)
        case .work:
            guard let id = sourceIds.first, let source = shelf.first(where: { $0.id == id }) else { return nil }
            return Self.work(source)
        }
    }

    /// Whether `text` (what the reader typed into the picker's filter)
    /// matches this scope's name or author, ignoring case.
    public func matches(_ text: String) -> Bool {
        let needle = DartText.trimmed(DartText.lowercased(text))
        if needle.isEmpty { return true }
        return [name, author ?? ""].contains { DartText.lowercased($0).contains(needle) }
    }

    /// By sort key, then by the text itself, comparing UTF-16 code units as
    /// Dart's `compareTo` does, so both apps list the same order.
    private static func precedes(_ a: (key: String, text: String), _ b: (key: String, text: String)) -> Bool {
        if !a.key.utf16.elementsEqual(b.key.utf16) { return a.key.utf16.lexicographicallyPrecedes(b.key.utf16) }
        return a.text.utf16.lexicographicallyPrecedes(b.text.utf16)
    }

    /// A shelf author worth scoping to: trimmed, and not a placeholder.
    static func authorName(_ author: String?) -> String? {
        let name = DartText.trimmed(author ?? "")
        if name.isEmpty || DartText.equal(name, "Miscellaneous") || DartText.equal(name, "Apocrypha") {
            return nil
        }
        return name
    }

    /// Lowercased, without a leading "The " or "A ", so "The Institutes"
    /// sorts under I.
    static func sortKey(_ text: String) -> String {
        let lower = DartText.lowercased(DartText.trimmed(text))
        for article in ["the ", "a ", "an "] where lower.utf16.starts(with: article.utf16) {
            return String(lower.utf16.dropFirst(article.utf16.count))!
        }
        return lower
    }
}
