import Foundation

/// Read seam for the LM02 Slice 3 blind-spot surface. Exposed as its own method
/// alongside Ability / Memory (not a "difficulty ∪ facts" union, idea-01 §12.2).
///
/// Pure local read; no network, no AI provider, no proficiency judgement.
public protocol LearnerBlindSpotProvider: Sendable {
    /// Recurring practice error patterns for one target language, aggregated
    /// compute-on-read from the learner's own dictation attempts. Returns an empty
    /// array (not nil/throw) when there are no dictation attempts.
    func blindSpots(languageCode: String) throws -> [BlindSpot]

    /// Whether the same report would contain at least this many occurrences.
    func hasOccurrences(atLeast threshold: Int, languageCode: String) throws -> Bool
}

public extension LearnerBlindSpotProvider {
    func hasOccurrences(atLeast threshold: Int, languageCode: String) throws -> Bool {
        guard threshold > 0 else { return true }
        var remaining = threshold
        for spot in try blindSpots(languageCode: languageCode) {
            if spot.occurrenceCount >= remaining { return true }
            remaining -= spot.occurrenceCount
        }
        return false
    }
}
