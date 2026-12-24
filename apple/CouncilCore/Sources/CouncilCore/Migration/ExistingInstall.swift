import Foundation
import GRDB

/// Whether this device already holds a reader's library: the evidence the
/// onboarding gate uses for someone who has been through setup but whose
/// `has_onboarded` flag this app can't see yet.
///
/// The Flutter app shows onboarding until `has_onboarded` is set
/// (lib/main.dart: `home: settings.hasOnboarded ? MainScreen : OnboardingScreen`),
/// and it gates on the flag rather than on an empty library, "so someone who
/// deliberately removed everything is not walked through setup again". The
/// native app keeps that rule, and reads the Flutter flag
/// (`flutter.has_onboarded`) too. But the flag can be out of reach: on the Mac
/// the Flutter app was sandboxed, so its preferences sit in its container
/// until Phase 7 copies them out, and a native build from before onboarding
/// existed never wrote one.
///
/// What Flutter's logic does imply is that a reader's own data can only exist
/// on the far side of onboarding: highlights, notes and conversations are
/// made on `MainScreen`, which isn't shown until the flag is set, and
/// collections are installed either from Browse (on `MainScreen`) or by
/// onboarding's own finish, which sets the flag straight afterwards. So any of
/// those on disk means the reader has been through setup, and showing it again
/// would be walking an existing reader through a first run.
///
/// Things that are *not* evidence, deliberately: the files merely existing
/// (both apps create `council_user.db` and install `theology.db` on first
/// launch, before onboarding), and a stored AI backend (Flutter's
/// `_openingBackend` writes one on first launch too).
public enum ExistingInstall {
    /// True when `supportDirectory` (the app's Application Support directory,
    /// where both apps keep these files) holds a highlight, note or
    /// conversation in `council_user.db`, or an installed collection in
    /// `theology.db`.
    ///
    /// Opens both files read-only and creates nothing: it runs before the app
    /// has opened them, so a file that is missing, unreadable or lacks the
    /// table counts as no evidence rather than being created or repaired here.
    ///
    /// Synchronous and touches the disk: call it off the main actor.
    public static func hasReaderData(in supportDirectory: URL) -> Bool {
        ownWriting(in: supportDirectory) == .present || hasCollections(in: supportDirectory)
    }

    /// Whether a file holds something of the reader's. `unknown` when the file
    /// is there but can't be read: whoever is about to replace it must not
    /// take that for an empty one.
    enum Evidence: Equatable, Sendable { case present, absent, unknown }

    /// The reader's own highlights, notes, chats and bookmarks set aside with
    /// no passage: what can't be downloaded again.
    static func ownWriting(in supportDirectory: URL) -> Evidence {
        rows(in: supportDirectory.appending(path: UserDatabase.fileName),
             tables: ["highlights", "notes", "conversations", "unplaced_bookmarks"])
    }

    /// Whether the library in `directory` holds writing of the reader's that
    /// the one in `other` doesn't. A thing counts as there only if it was made
    /// at the same time, which a copy keeps, and says the same: a note written
    /// on since it was copied, or a chat gone on with, does not. True if either
    /// can't be read: better to say so than to leave something behind in
    /// silence.
    static func hasWriting(in directory: URL, missingFrom other: URL) -> Bool {
        guard let theirs = writing(in: directory), let ours = writing(in: other) else { return true }
        return !theirs.isSubset(of: ours)
    }

    private static func writing(in directory: URL) -> Set<String>? {
        let file = directory.appending(path: UserDatabase.fileName)
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        var configuration = Configuration()
        configuration.readonly = true
        guard let queue = try? DatabaseQueue(path: file.path, configuration: configuration) else { return nil }
        return try? queue.read { db in
            var found = Set<String>()
            // What the reader made, and not where it stands in a text: an
            // update can move that in the one library and not the other.
            for (table, parts) in [("highlights", ["created_at", "colour", "quote"]),
                                   ("notes", ["created_at", "quote", "body"]),
                                   ("conversations", ["created_at", "title"]),
                                   ("conversation_messages", ["created_at", "is_user", "text"]),
                                   ("unplaced_bookmarks", ["added_at", "title", "preview"])]
            where try db.tableExists(table) {
                // The names are this file's own constants, never input.
                // `quote` keeps the parts apart, and a null from an empty one.
                let row = parts.map { "quote(\($0))" }.joined(separator: " || ' ' || ")
                found.formUnion(try String.fetchAll(db, sql: "SELECT '\(table) ' || \(row) FROM \(table)"))
            }
            return found
        }
    }

    /// Whether the corpus there holds a downloaded collection.
    static func hasCollections(in supportDirectory: URL) -> Bool {
        rows(in: supportDirectory.appending(path: CorpusConstants.databaseFileName),
             tables: ["installed_collections"]) == .present
    }

    /// Whether any of `tables` in the SQLite file at `file` has a row.
    static func rows(in file: URL, tables: [String]) -> Evidence {
        guard FileManager.default.fileExists(atPath: file.path) else { return .absent }
        var configuration = Configuration()
        configuration.readonly = true
        guard let queue = try? DatabaseQueue(path: file.path, configuration: configuration) else { return .unknown }
        let found = try? queue.read { db -> Bool in
            for table in tables where try db.tableExists(table) {
                // The names are this file's own constants, never input.
                if try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM \(table))") == true {
                    return true
                }
            }
            return false
        }
        return found.map { $0 ? .present : .absent } ?? .unknown
    }
}
