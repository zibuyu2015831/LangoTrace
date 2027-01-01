/// One transcript page returned by a local companion repository.
/// Messages are ordered oldest-first so callers can prepend them directly.
public struct CompanionMessagePage: Equatable, Sendable {
    public static let size = 50

    public let messages: [CompanionMessage]
    public let hasEarlierMessages: Bool

    public init(messages: [CompanionMessage], hasEarlierMessages: Bool) {
        self.messages = messages
        self.hasEarlierMessages = hasEarlierMessages
    }
}
