/// UI-safe failure categories for loading a local Companion conversation.
/// Database and repository details stay inside the App boundary.
public enum CompanionLoadFailure: Error, Equatable, Sendable {
    case unavailable
    case other
}
