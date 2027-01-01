import Foundation
import LangoTraceCore

public extension ReadingDocumentStore {
    func beginEditing(document: ReadingLibraryDocumentContent) {
        editorSession += 1
        draftTitle = document.title
        draftBody = document.body
        saveState = .idle
        saveFailure = nil
        isEditorPresented = true
    }

    func updateDraft(title: String, body: String) {
        draftTitle = title
        draftBody = body
        if saveState == .failed {
            saveState = .idle
            saveFailure = nil
        }
    }

    func markSavingEdit() {
        saveState = .loading
        saveFailure = nil
    }

    func completeSavingEdit(with document: ReadingLibraryDocumentContent) {
        replaceDocument(
            documentID: document.id,
            spaceID: document.spaceID,
            contentRevision: document.contentRevision
        )
        draftTitle = document.title
        draftBody = document.body
        saveState = .idle
        saveFailure = nil
        isEditorPresented = false
    }

    func failSavingEdit(_ error: Error) {
        saveState = .failed
        if let updateError = error as? ReadingDocumentUpdateError, updateError == .emptyBody {
            saveFailure = .emptyBody
        } else {
            saveFailure = .generic
        }
    }

    func cancelEditing() {
        editorSession += 1
        isEditorPresented = false
        saveState = .idle
        saveFailure = nil
    }
}

extension ReadingDocumentStore {
    func saveEdits(
        _ document: ReadingLibraryDocumentContent, in library: ReadingLibraryStore, platform: ReadingPlatformRole
    ) async {
        guard isEditorPresented, saveState != .loading,
              document.id == documentID, document.spaceID == spaceID,
              library.selectedDocument.map(ReadingSourceVersion.init) == ReadingSourceVersion(document)
        else { return }
        let session = editorSession
        markSavingEdit()
        do {
            let input = try ReadingDocumentUpdateInput(
                documentID: document.id, spaceID: document.spaceID, title: draftTitle,
                body: draftBody, sourceFormat: document.sourceFormat
            )
            let updated = try await library.saveDocumentEdits(input, platform: platform)
            guard session == editorSession else { return }
            completeSavingEdit(with: updated)
        } catch {
            guard session == editorSession else { return }
            failSavingEdit(error)
        }
    }
}
