import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@Suite("Memory source context")
struct MemorySourceTests {
    @Test("A detached card cannot infer a source from its text or a different space")
    func detached() {
        #expect(MemorySourceRequest(card: card(nil), spaceID: "s") == nil)
        #expect(MemorySourceRequest(card: card(""), spaceID: "s") == nil)
        #expect(MemorySourceRequest(card: card("entry"), spaceID: "other") == nil)
        #expect(MemorySourceRequest(card: card("entry", space: "é"), spaceID: "e\u{301}") == nil)
    }

    @Test("Resolve only the current local body with SQLite-exact entry and space IDs")
    func exactSource() throws {
        let composed = "é"
        let decomposed = "e\u{301}"
        let source = try #require(MemorySourceRequest(card: card(composed), spaceID: "s"))
        var entry = LearningEntry(
            id: composed, spaceID: "s", title: "Note", body: "First", source: .typedText, scene: "",
            createdAt: Date(timeIntervalSince1970: 0)
        )
        let other = LearningEntry(
            id: decomposed, spaceID: "s", title: "Note", body: "Other", source: .typedText, scene: "",
            createdAt: entry.createdAt
        )
        let foreign = LearningEntry(
            id: composed, spaceID: "other", title: "Note", body: "Private", source: .typedText, scene: "",
            createdAt: entry.createdAt
        )
        #expect(source.resolve(in: [other, foreign], spaceID: "s") == nil)
        #expect(source.resolve(in: [other, foreign, entry], spaceID: "s")?.body == "First")
        entry.body = "Edited"
        #expect(source.resolve(in: [entry], spaceID: "s")?.body == "Edited")
        #expect(source.resolve(in: [entry], spaceID: "other") == nil)
        #expect(source.resolve(in: [], spaceID: "s") == nil)
    }

    private func card(_ entry: String?, space: String = "s") -> DepositedMemoryItem {
        DepositedMemoryItem(
            id: "card", spaceID: space, entryID: entry, sourceKind: .candidate, sourceCandidateID: nil,
            kind: .sentence, text: "Note", note: "", exampleTarget: "", exampleNative: "", difficulty: .easy,
            createdAt: Date(timeIntervalSince1970: 1)
        )
    }
}
