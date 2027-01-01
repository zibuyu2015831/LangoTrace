import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Reading editor consistency")
struct ReadingEditorConsistencyTests {
    private let space = LanguageSpacePreview(
        id: "s", name: "Test", nativeLanguage: "中文", targetLanguage: "English",
        targetLanguageCode: "en", level: .a2
    )

    private static func source() -> ReadingLibraryDocumentContent {
        ReadingLibraryDocumentContent(
            id: "a", spaceID: "s", title: "Before", body: "a",
            sourceFormat: .markdown, targetLanguageCode: "en", contentRevision: 1, structureVersion: 1
        )
    }

    private func editorActions() -> ReadingLibraryActions {
        var actions = ReadingLibraryActions.disabled
        let document = Self.source()
        actions.loadDocument = { _, _ in document }
        return actions
    }

    @Test("A conflict keeps the draft and the original snapshot, even after the selected title changed")
    func preserveConflictDraft() async throws {
        var actions = editorActions()
        actions.updateDocument = { input in
            #expect(input.original.title == "Initial")
            throw ReadingDocumentUpdateError.conflict
        }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        await store.openDocument("a")
        let selected = try #require(store.selectedDocument)
        var original = selected
        original.title = "Initial"
        let editor = ReadingDocumentStore(
            documentID: "a", spaceID: "s",
            explanationAction: { _ in throw ReadingLibraryActionError.unavailable }, ttsAction: { _ in .cancelled }
        )
        editor.beginEditing(document: original)
        editor.updateDraft(title: "My draft", body: "My text")
        await editor.saveEdits(selected, in: store, platform: .phone)
        #expect(editor.saveFailure?.messageKey == "reading.editor.error.conflict")
        #expect(editor.isEditorPresented)
        #expect(editor.draftTitle == "My draft")
        #expect(editor.draftBody == "My text")
        #expect(store.selectedDocument == selected)
    }

    @Test("A title change keeps the current selection and explained sentences")
    func preserveRenameContext() {
        var original = Self.source()
        let editor = ReadingDocumentStore(
            documentID: "a", spaceID: "s",
            explanationAction: { _ in throw ReadingLibraryActionError.unavailable }, ttsAction: { _ in .cancelled }
        )
        editor.beginEditing(document: original)
        editor.selectedText = "a"
        editor.explainedSentenceIDs = ["stable"]
        original.title = "After"
        editor.completeSavingEdit(with: original)
        #expect(!editor.isEditorPresented)
        #expect(editor.selectedText == "a")
        #expect(editor.explainedSentenceIDs == ["stable"])
    }

    @Test("Renaming an opened search hit retains its unconsumed jump and rendering")
    func preserveRenameSearchAnchor() async throws {
        var actions = editorActions()
        actions.updateDocument = { input in
            var saved = input.original
            saved.title = input.title
            return saved
        }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        await store.openDocument("a", searchQuery: "a")
        let before = try #require(store.selectedDocument)
        let token = store.readingOpenToken
        let rendering = try #require(store.selectedPresentation)
        let rename = try ReadingDocumentUpdateInput(original: before, title: "Renamed", body: before.body)
        let updated = try await store.saveDocumentEdits(rename, platform: .phone)
        #expect(store.selectedDocument?.title == "Renamed")
        #expect(store.selectedPresentation == rendering)
        #expect(store.takeSearchAnchor(for: ReadingSourceVersion(updated), token: token)?.blockIndex == 0)
    }
}
