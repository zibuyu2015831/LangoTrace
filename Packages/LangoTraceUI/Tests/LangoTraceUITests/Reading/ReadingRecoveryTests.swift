import LangoTraceCore
@testable import LangoTraceUI
import Testing

private func readingDocument(_ id: String, _ space: String, _ title: String) -> ReadingLibraryDocumentContent {
    ReadingLibraryDocumentContent(
        id: id, spaceID: space, title: title, body: title, sourceFormat: .plainText,
        targetLanguageCode: "en", contentRevision: 1, structureVersion: 1
    )
}

private actor ReadingRecoveryProbe {
    var count = 0

    func load(id: String, space: String) throws -> ReadingLibraryDocumentContent? {
        count += 1
        if count == 1 { throw ReadingLibraryActionError.unavailable }
        if count == 2 { return nil }
        return readingDocument(id, space, "Recovered")
    }
}

@MainActor
struct ReadingRecoveryTests {
    private let space = LanguageSpacePreview(
        id: "s", name: "English", nativeLanguage: "zh", targetLanguage: "en", level: .a2
    )

    @Test("Open failures can be retried without leaking a previous space or document")
    func openRecovery() async {
        let probe = ReadingRecoveryProbe()
        var actions = ReadingLibraryActions.disabled
        actions.loadDocument = { id, space in try await probe.load(id: id, space: space) }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        var failures = 0
        await store.openDocument("a", onCurrentFailure: { failures += 1 })
        #expect(failures == 1)
        #expect(store.failedDocumentID == "a")
        await store.openDocument("b")
        #expect(store.failedDocumentID == "b")
        await store.openDocument("b")
        #expect(store.failedDocumentID == nil)
        #expect(store.selectedDocument?.title == "Recovered")
    }

    @Test("Stale open failures never replace a more recent opening of the same ID")
    func lateOpenFailure() async {
        let gate = ReadingMutationGate()
        let probe = ReadingRecoveryProbe()
        var actions = ReadingLibraryActions.disabled
        actions.loadDocument = { id, space in
            if await probe.count == 0 {
                _ = try? await probe.load(id: id, space: space)
                await gate.suspend()
                throw ReadingLibraryActionError.unavailable
            }
            return readingDocument(id, space, "New")
        }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        var failures = 0
        let first = Task { await store.openDocument("a", onCurrentFailure: { failures += 1 }) }
        await gate.waitForEntry()
        await store.openDocument("a")
        gate.release.continuation.finish()
        _ = await first.value
        #expect(store.failedDocumentID == nil)
        #expect(store.selectedDocument?.title == "New")
        #expect(failures == 0)
    }

    @Test("A deleted target and previous space have no retry action")
    func failedOpenIsolation() async {
        var actions = ReadingLibraryActions.disabled
        actions.loadDocument = { _, _ in nil }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        await store.openDocument("a")
        await store.softDelete("a")
        #expect(store.failedDocumentID == nil)
        await store.openDocument("a")
        store.replaceLanguageSpace(.init(
            id: "other", name: "Japanese", nativeLanguage: "zh", targetLanguage: "ja", level: .a2
        ))
        #expect(store.failedDocumentID == nil)
    }

    @Test("A library load error clears after a successful retry")
    func reloadRecovery() async {
        let probe = ReadingRecoveryProbe()
        var actions = ReadingLibraryActions.disabled
        actions.listDocumentsPage = { space, _ in
            _ = try await probe.load(id: "a", space: space)
            return ReadingLibraryPage(documents: [], nextCursor: nil)
        }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        await store.reload()
        #expect(store.loadState == .failed)
        await store.reload()
        #expect(store.loadState == .idle)
        #expect(await probe.count == 2)
    }
}
