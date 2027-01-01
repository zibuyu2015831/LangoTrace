import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@MainActor
struct ReadingViewportTests {
    private let source = ReadingSourceVersion(documentID: "d", spaceID: "s", revision: 3, structure: 2)
    private let frames = [
        CGRect(x: 0, y: 40, width: 300, height: 100),
        CGRect(x: 0, y: 160, width: 300, height: 400),
        CGRect(x: 0, y: 580, width: 300, height: 60),
    ]

    private func rect(_ origin: CGFloat, height: CGFloat = 150) -> CGRect {
        CGRect(x: 0, y: origin, width: 300, height: height)
    }

    @Test("Reading resumes in a reflowed paragraph, with the header excluded from the percentage")
    func resume() throws {
        let layout = try #require(ReadingViewportLayout(frames: frames, lengths: [3, 100, 12]))
        let mark = try #require(layout.position(in: rect(360), source: source))
        #expect(mark.percent == 53)
        #expect(mark.anchor?.blockIndex == 1)
        #expect(mark.anchor?.characterOffset == 50)
        #expect(mark.completedAt == nil)
        let reflow = try #require(ReadingViewportLayout(frames: [rect(0), rect(180, height: 200)], lengths: [3, 100]))
        #expect(reflow.restore(mark, source: source) == 280)
    }

    @Test("Missing, invalid and outdated anchors fall back to percentage")
    func stale() throws {
        let layout = try #require(ReadingViewportLayout(frames: frames, lengths: [3, 100, 12]))
        for anchor: ReadingPosition.Anchor? in [
            nil, .init(blockIndex: 0, characterOffset: 4, structureVersion: 2, contentRevision: 3),
            .init(blockIndex: -1, characterOffset: 0, structureVersion: 2, contentRevision: 3),
            .init(blockIndex: 0, characterOffset: 0, structureVersion: 1, contentRevision: 3),
            .init(blockIndex: 0, characterOffset: 0, structureVersion: 2, contentRevision: 2),
        ] {
            #expect(layout.restore(.init(percent: 50, anchor: anchor, completedAt: nil), source: source) == 340)
        }
    }

    @Test("The final block must reach the visible bottom, including tall and short documents")
    func completion() throws {
        let layout = try #require(ReadingViewportLayout(frames: frames, lengths: [3, 100, 12]))
        #expect(layout.position(in: rect(480), source: source)?.completedAt == nil)
        #expect(layout.position(in: rect(490), source: source)?.percent == 100)
        #expect(layout.position(in: rect(490), source: source)?.completedAt != nil)
        let single = try #require(ReadingViewportLayout(frames: [rect(0, height: 450)], lengths: [600]))
        #expect(single.position(in: rect(300), source: source)?.completedAt != nil)
        #expect(single.position(in: rect(0, height: 600), source: source)?.completedAt != nil)
        #expect(single.position(in: .zero, source: source) == nil)
        #expect(ReadingViewportLayout(frames: [], lengths: []) == nil)
        #expect(ReadingViewportLayout(frames: frames, lengths: [1]) == nil)
        #expect(ReadingViewportLayout(frames: [rect(10), rect(0)], lengths: [3, 2]) == nil)
    }

    @Test("Restoring a saved position near the end does not mark the article read by itself")
    func noAutomaticCompletionOnRestore() throws {
        let layout = try #require(ReadingViewportLayout(frames: frames, lengths: [3, 100, 12]))
        let session = ReadingViewportSession()
        var saved: [ReadingPosition] = []
        _ = session.install(layout, source: source, saved: .init(percent: 85, anchor: nil, completedAt: nil)) {
            saved.append($0)
        }
        session.observe(rect(490))
        session.flush()
        #expect(saved.isEmpty)
        session.interact()
        session.observe(rect(491))
        session.flush()
        #expect(saved.count == 1)
    }

    @Test("Bottom overscroll showing only the tail of a normal paragraph is insufficient")
    func bottomBounce() throws {
        let layout = try #require(ReadingViewportLayout(frames: frames, lengths: [3, 100, 12]))
        #expect(layout.position(in: rect(600, height: 80), source: source)?.completedAt == nil)
    }

    @Test("All reader containers capture positions without calling a provider")
    func wiring() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LangoTraceUI")
        let views = try String(contentsOf: root.appendingPathComponent("ReadingViews.swift"), encoding: .utf8)
        #expect(views.components(separatedBy: "ReadingProgressScroll(").count == 4)
        let scroll = try String(contentsOf: root.appendingPathComponent("ReadingProgressScroll.swift"), encoding: .utf8)
        let hooks = [".onScrollGeometryChange", ".scrollPosition(", ".onDisappear", "scenePhase", "saveReadingProgress"]
        for hook in hooks {
            #expect(scroll.contains(hook))
        }
        #expect(!scroll.contains("explainSelection"))
        #expect(!scroll.contains("playSelection"))
    }
}

extension ReadingViewportTests {
    @Test("Restoration ignores transient first frames and coalesces a burst into the final position")
    func coalescing() throws {
        let layout = try #require(ReadingViewportLayout(frames: frames, lengths: [3, 100, 12]))
        let session = ReadingViewportSession()
        var saved: [ReadingPosition] = []
        let savedPosition = ReadingPosition(percent: 50, anchor: nil, completedAt: nil)
        session.observe(rect(0))
        let target = session.install(layout, source: source, saved: savedPosition) { saved.append($0) }
        #expect(target == 340)
        session.flush()
        #expect(saved.isEmpty)
        session.observe(rect(340))
        session.interact()
        for index in 1 ... 1000 {
            session.observe(rect(340 + CGFloat(index) / 10))
        }
        #expect(saved.isEmpty)
        session.flush()
        session.flush()
        #expect(saved.count == 1)
        #expect(saved.first?.anchor?.characterOffset == 70)
        #expect(session.install(layout, source: source, saved: savedPosition) { saved.append($0) } == nil)
    }

    @Test("Manual scrolling before layout wins and a brief visit to the end survives a return scroll")
    func readsBeforeRestore() throws {
        let layout = try #require(ReadingViewportLayout(frames: frames, lengths: [3, 100, 12]))
        let session = ReadingViewportSession()
        var saved: [ReadingPosition] = []
        session.interact()
        session.observe(rect(490))
        let target = session.install(layout, source: source, saved: .init(percent: 10, anchor: nil, completedAt: nil)) {
            saved.append($0)
        }
        #expect(target == nil)
        session.observe(rect(360))
        session.flush()
        #expect(saved.count == 1)
        #expect(saved.first?.completedAt != nil)
        #expect(saved.first?.percent == 53)
    }
}

extension ReadingViewportTests {
    @Test("Flushing the final viewport and reopening in a new store round-trips through GRDB")
    func databaseRoundTrip() async throws {
        let database = try AppDatabase.inMemory()
        let space = try GRDBLanguageSpaceRepository(database: database).createLanguageSpace(input: .init(
            nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .a2, displayName: "English"
        ))
        let repository = GRDBReadingLibraryRepository(database: database)
        let imported = try repository.importInlineDocument(.init(
            spaceID: space.id, title: "Bookmark", body: "A👩🏽‍💻BC", sourceFormat: .plainText,
            adapterID: "plain-text.v1", adapterVersion: 1, targetLanguageCode: "en",
            originalFilename: nil, originalFileExtension: nil, originalMimeType: nil,
            originalUTI: nil, originalByteSize: nil
        ))
        var actions = ReadingLibraryActions.disabled
        actions.markDocumentOpened = { _, _ in }
        actions.loadDocument = { try repository.documentContent(id: $0, spaceID: $1) }
        actions.updateReadingProgress = { id, spaceID, percent, block, offset, structure, revision, completion in
            try repository.updateReadingProgress(
                documentID: id, spaceID: spaceID, percent: percent, blockIndex: block, characterOffset: offset,
                structureVersion: structure, contentRevision: revision, completedAt: completion
            )
        }
        let first = ReadingLibraryStore(languageSpace: space.preview, actions: actions)
        await first.openDocument(imported.id)
        let document = try #require(first.selectedDocument)
        let version = ReadingSourceVersion(document)
        let layout = try #require(ReadingViewportLayout(frames: [rect(0, height: 500)], lengths: [document.body.count]))
        let session = ReadingViewportSession()
        _ = session.install(layout, source: version, saved: nil) { first.saveReadingProgress($0, for: version) }
        session.interact()
        session.observe(rect(250))
        session.flush()
        await first.waitForReadingProgress()

        let reopened = ReadingLibraryStore(languageSpace: space.preview, actions: actions)
        await reopened.openDocument(imported.id)
        let position = try #require(reopened.selectedDocument?.readingPosition)
        #expect(position.percent == 50)
        #expect(position.anchor?.characterOffset == 2)
        #expect(layout.restore(position, source: version) == 250)
    }
}

extension ReadingViewportTests {
    @Test("A search location takes precedence over a different saved position without writing it back")
    func searchBeforeResume() throws {
        let layout = try #require(ReadingViewportLayout(frames: frames, lengths: [3, 100, 12]))
        let session = ReadingViewportSession()
        let mark = ReadingPosition(percent: 80, anchor: nil, completedAt: nil)
        let match = ReadingPosition.Anchor(blockIndex: 1, characterOffset: 50, structureVersion: 2, contentRevision: 3)
        var saved: [ReadingPosition] = []
        let target = session.install(layout, source: source, saved: mark, searchAnchor: match) { saved.append($0) }
        #expect(target == 360)
        session.observe(rect(360))
        session.flush()
        #expect(saved.isEmpty)
    }
}

extension ReadingViewportTests {
    @Test("Search alone does not complete or overwrite a short document when layout settles")
    func searchIsNotProgress() throws {
        let layout = try #require(ReadingViewportLayout(frames: frames, lengths: [3, 100, 12]))
        let session = ReadingViewportSession()
        let match = ReadingPosition.Anchor(blockIndex: 1, characterOffset: 50, structureVersion: 2, contentRevision: 3)
        var saved: [ReadingPosition] = []
        _ = session.install(layout, source: source, saved: nil, searchAnchor: match) { saved.append($0) }
        session.observe(rect(0, height: 900))
        _ = session.install(layout, source: source, saved: nil) { saved.append($0) }
        session.flush()
        #expect(saved.isEmpty)
    }
}
