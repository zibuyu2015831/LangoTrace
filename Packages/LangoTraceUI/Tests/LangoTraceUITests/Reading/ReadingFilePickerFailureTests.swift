import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Reading file picker failures")
struct ReadingFilePickerFailureTests {
    @Test("current file picker failures surface failed import state")
    func currentFilePickerFailureSurfacesFailedImportState() {
        let store = ReadingLibraryStore(
            languageSpace: makeSpace(id: "space-a", targetLanguageCode: "en")
        )

        store.handleFileImportFailure(
            for: store.spaceGeneration,
            error: CocoaError(.fileReadUnknown)
        )

        #expect(store.importState == .failed)
    }

    @Test("stale file picker failures cannot affect a newer language space")
    func staleFilePickerFailureCannotAffectNewSpace() {
        let store = ReadingLibraryStore(
            languageSpace: makeSpace(id: "space-a", targetLanguageCode: "en")
        )
        let staleSession = store.spaceGeneration

        store.replaceLanguageSpace(makeSpace(id: "space-b", targetLanguageCode: "ja"))
        store.handleFileImportFailure(for: staleSession, error: CocoaError(.fileReadUnknown))

        #expect(store.importState == .idle)
    }

    @Test("user cancellation keeps the import state neutral")
    func userCancellationKeepsImportStateNeutral() {
        let store = ReadingLibraryStore(
            languageSpace: makeSpace(id: "space-a", targetLanguageCode: "en")
        )

        store.handleFileImportFailure(
            for: store.spaceGeneration,
            error: CocoaError(.userCancelled)
        )

        #expect(store.importState == .idle)
    }

    private func makeSpace(id: String, targetLanguageCode: String) -> LanguageSpacePreview {
        LanguageSpacePreview(
            id: id,
            name: "Space \(id)",
            nativeLanguage: "中文",
            targetLanguage: targetLanguageCode,
            targetLanguageCode: targetLanguageCode,
            level: .a2
        )
    }
}
