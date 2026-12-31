/// UI-safe failure categories for local Companion conversation mutations.
/// Database and repository details stay inside the App boundary and are never
/// surfaced as user-facing text.
public enum CompanionMutationFailure: Error, Equatable, Sendable {
    case unavailable
    case other
}
