import Foundation
import GRDB
import LangoTraceCore

/// Resolve an editor snapshot in the same transaction that will apply it.
/// Progress and favorite changes are independent of title and body edits.
enum ReadingDocumentChange: Equatable {
    case unchanged
    case rename
    case replaceBody(languageCode: String)

    init(
        checking input: ReadingDocumentUpdateInput, in db: Database,
        diagnosticLogger: any DiagnosticLogging, clock: @escaping @Sendable () -> Date
    ) throws {
        let original = input.original
        guard let documentRow = try Row.fetchOne(db, sql: """
        SELECT d.library_status, d.source_format, d.title, d.content_revision,
               d.structure_version, d.target_language_code,
               d.body IS ? COLLATE BINARY AS same_original, d.body IS ? COLLATE BINARY AS same_edit
        FROM reading_documents AS d JOIN language_spaces AS s ON s.id = d.space_id
        WHERE d.id = ? AND d.space_id = ? AND s.deleted_at IS NULL
        """, arguments: [original.body, input.body, input.documentID, input.spaceID]) else {
            throw ReadingLibraryRepositoryError.documentNotFound
        }
        let libraryStatus = StoredEnumDecoding.decode(
            ReadingLibraryStatus.self,
            from: documentRow["library_status"] as String,
            fallback: .softDeleted,
            context: "reading_documents.library_status",
            diagnosticLogger: diagnosticLogger,
            clock: clock
        )
        guard libraryStatus == .active else {
            throw ReadingLibraryRepositoryError.softDeletedDocumentNotEditable
        }

        let currentFormat = StoredEnumDecoding.decode(
            ReadingSourceFormat.self,
            from: documentRow["source_format"] as String,
            fallback: .plainText,
            context: "reading_documents.source_format",
            diagnosticLogger: diagnosticLogger,
            clock: clock
        )
        guard currentFormat == input.sourceFormat else {
            throw ReadingLibraryRepositoryError.sourceFormatChangeNotAllowed
        }

        guard documentRow["content_revision"] as Int == original.contentRevision,
              documentRow["structure_version"] as Int == original.structureVersion,
              (documentRow["title"] as String).utf8.elementsEqual(original.title.utf8),
              documentRow["same_original"] as Bool
        else { throw ReadingDocumentUpdateError.conflict }

        // A canonically equivalent edit can still shift all following UTF-16 offsets.
        if !(documentRow["same_edit"] as Bool) {
            self = .replaceBody(languageCode: documentRow["target_language_code"])
        } else if !input.title.utf8.elementsEqual(original.title.utf8) {
            self = .rename
        } else {
            self = .unchanged
        }
    }
}
