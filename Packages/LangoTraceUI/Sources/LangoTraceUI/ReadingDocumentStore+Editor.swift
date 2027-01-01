import Foundation
import LangoTraceCore

public extension ReadingDocumentStore {
    func beginEditing(document: ReadingLibraryDocumentContent) {
        editorSession += 1
        editingOriginal = document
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
        if let editingOriginal, editingOriginal.hasSameReadingSource(as: document) {
            editorSession += 1
            self.editingOriginal = nil
        } else {
            replaceDocument(
                documentID: document.id,
                spaceID: document.spaceID,
                contentRevision: document.contentRevision
            )
        }
        draftTitle = document.title
        draftBody = document.body
        saveState = .idle
        saveFailure = nil
        isEditorPresented = false
    }

    func failSavingEdit(_ error: Error) {
        saveState = .failed
        switch error as? ReadingDocumentUpdateError {
        case .emptyBody: saveFailure = .emptyBody
        case .conflict: saveFailure = .conflict
        case nil: saveFailure = .generic
        }
    }

    func cancelEditing() {
        editorSession += 1
        editingOriginal = nil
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
              let editingOriginal,
              editingOriginal.id.utf8.elementsEqual(document.id.utf8),
              editingOriginal.spaceID.utf8.elementsEqual(document.spaceID.utf8),
              document.id == documentID, document.spaceID == spaceID,
              library.selectedDocument.map(ReadingSourceVersion.init) == ReadingSourceVersion(document)
        else { return }
        let session = editorSession
        markSavingEdit()
        do {
            let input = try ReadingDocumentUpdateInput(
                original: editingOriginal, title: draftTitle, body: draftBody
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

extension ReadingLibraryDocumentContent {
    func hasSameReadingSource(as other: Self) -> Bool {
        ReadingSourceVersion(self) == ReadingSourceVersion(other)
            && sourceFormat == other.sourceFormat
            && body.utf8.elementsEqual(other.body.utf8)
    }
}
