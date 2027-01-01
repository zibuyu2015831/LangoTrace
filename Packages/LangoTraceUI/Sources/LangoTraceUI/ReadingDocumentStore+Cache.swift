import Foundation
import LangoTraceCore

public extension ReadingDocumentStore {
    /// Called on document open / replace
    @MainActor
    internal func loadCacheForDocument() async {
        guard let repo = cacheStorage else { return }
        let docID = documentID
        let rev = contentRevision
        do {
            try await repo.pruneStale(documentID: docID, currentContentRevision: rev)
            let ids = try await repo.loadExplainedSentenceIDs(
                documentID: docID,
                contentRevision: rev
            )
            guard documentID == docID, contentRevision == rev else {
                // The document changed while loading; discard the stale backfill.
                return
            }
            explainedSentenceIDs.formUnion(ids)
        } catch {
            // cache load failure is non-blocking
        }
    }

    /// Returns the sentenceID when the current fragment selection's containing sentence has
    /// a prior explanation but the exact sourceAnchorID is not in memory cache.
    var overlappingExplainedSentenceID: String? {
        guard let selection = selectedSelection,
              selection.selectionScope == .textFragment,
              explainedSentenceIDs.contains(selection.sentenceID) else { return nil }
        let cacheKey = "\(selection.sourceAnchorID):\(currentExplanationMode.rawValue)"
        guard explanationCache[cacheKey] == nil else { return nil }
        return selection.sentenceID
    }

    /// Fetch the cached entry for the overlapping sentence and display it.
    func showOverlappingExplainedSentenceResult() {
        guard explanationState != .loading, let sentenceID = overlappingExplainedSentenceID else { return }
        let repo = cacheStorage
        let docID = documentID
        let spaceID = spaceID
        let rev = contentRevision
        let token = generation
        Task { @MainActor in
            guard let entry = try? await repo?.lookupBySentenceID(
                documentID: docID,
                contentRevision: rev,
                sentenceID: sentenceID
            ) else { return }
            guard isCurrent(token: token, documentID: docID, spaceID: spaceID), contentRevision == rev else {
                // The document changed while looking up; discard the stale result.
                return
            }
            explanationResult = entry.result
            explanationSource = .cache
            explanationState = .idle
            let key = "\(entry.sourceAnchorID):\(entry.explanationLanguageMode.rawValue)"
            explanationCache[key] = entry
        }
    }

    /// Delete the current explanation from cache and fire a fresh AI request.
    func regenerateExplanation() {
        guard let selection = selectedSelection ?? fallbackSelection else { return }
        let cacheKey = "\(selection.sourceAnchorID):\(currentExplanationMode.rawValue)"

        if let existing = explanationCache[cacheKey] {
            explanationCache.removeValue(forKey: cacheKey)
            if let repo = cacheStorage {
                enqueueCachePersistence {
                    try? await repo.delete(id: existing.id)
                }
            }
        }

        explanationResult = nil
        explanationSource = nil

        explainSelection()
    }
}
