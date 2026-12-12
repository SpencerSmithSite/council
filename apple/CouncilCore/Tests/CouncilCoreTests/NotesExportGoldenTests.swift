import Foundation
import Testing
@testable import CouncilCore

// The Swift side of shared/golden/export/export.json: the Markdown file the
// Flutter app's lib/src/services/notes_export.dart writes for each case,
// reproduced by CouncilCore/UserData/NotesExport.swift. The Flutter side
// writes and checks the same file in test/notes_export_golden_test.dart.
// Inputs are user-database rows and stored bookmarks with local timestamps,
// read here in the device's time zone as both apps read them.

struct GoldenExportCase: Decodable, Sendable, CustomTestStringConvertible {
    struct NoteRow: Decodable, Sendable {
        let id: Int
        let content_unit_id: Int?
        let char_start: Int?
        let char_end: Int?
        let quote: String?
        let body: String
        let source_title: String?
        let unit_title: String?
        let reference: String?
        let created_at: String
        let updated_at: String
    }

    struct HighlightRow: Decodable, Sendable {
        let id: Int
        let content_unit_id: Int
        let char_start: Int
        let char_end: Int
        let colour: String
        let quote: String
        let source_title: String?
        let unit_title: String?
        let reference: String?
        let created_at: String
        let updated_at: String
    }

    struct BookmarkEntry: Decodable, Sendable {
        let contentId: Int
        let title: String
        let source: String
        let preview: String?
        let addedAt: String
    }

    let id: String
    let exportedAt: String
    let notes: [NoteRow]
    let highlights: [HighlightRow]
    let bookmarks: [BookmarkEntry]
    let filename: String
    let markdown: String

    var testDescription: String { id }
}

private struct GoldenExportFile: Decodable {
    let cases: [GoldenExportCase]
}

enum GoldenExport {
    static let cases: [GoldenExportCase] = {
        do {
            let data = try Data(contentsOf: Repo.golden("export/export.json"))
            return try JSONDecoder().decode(GoldenExportFile.self, from: data).cases
        } catch {
            fatalError("Could not read shared/golden/export/export.json: \(error)")
        }
    }()
}

private func local(_ text: String) -> Date {
    guard let date = DartDateTime.date(from: text) else {
        Issue.record("unreadable timestamp \(text)")
        return .distantPast
    }
    return date
}

@Suite("Notes export golden fixture")
struct NotesExportGoldenTests {
    @Test func fixtureIsPresent() {
        let cases = GoldenExport.cases
        #expect(cases.count >= 4)
        #expect(Set(cases.map(\.id)).count == cases.count)
    }

    @Test(arguments: GoldenExport.cases)
    func export(_ golden: GoldenExportCase) {
        let notes = golden.notes.map {
            Note(id: $0.id, contentUnitId: $0.content_unit_id, charStart: $0.char_start, charEnd: $0.char_end,
                 quote: $0.quote, body: $0.body, sourceTitle: $0.source_title, unitTitle: $0.unit_title,
                 reference: $0.reference, createdAt: local($0.created_at), updatedAt: local($0.updated_at))
        }
        let highlights = golden.highlights.map {
            Highlight(id: $0.id, contentUnitId: $0.content_unit_id, charStart: $0.char_start,
                      charEnd: $0.char_end, colour: $0.colour, quote: $0.quote, sourceTitle: $0.source_title,
                      unitTitle: $0.unit_title, reference: $0.reference, createdAt: local($0.created_at),
                      updatedAt: local($0.updated_at))
        }
        let bookmarks = golden.bookmarks.map {
            Bookmark(contentId: $0.contentId, title: $0.title, source: $0.source, preview: $0.preview,
                     addedAt: local($0.addedAt))
        }
        let exportedAt = local(golden.exportedAt)
        let markdown = NotesExport.markdown(notes: notes, highlights: highlights, bookmarks: bookmarks,
                                            exportedAt: exportedAt)
        #expect(markdown == golden.markdown)
        #expect(NotesExport.filename(exportedAt: exportedAt) == golden.filename)
    }
}
