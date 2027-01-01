/// A continuation carries the original scope and the raw SQLite sort key.
/// Keep the timestamp as stored: conversion through Date can lose precision.
public struct MemoryPageRequest: Equatable, Sendable {
    public enum Filter: Sendable { case all, mastered }

    public struct Position: Equatable, Sendable {
        public let createdAt: Double
        public let id: String
    }

    public let spaceID: String
    public let filter: Filter
    public let focusedItemID: String?
    public let limit: Int
    public private(set) var after: Position?

    public init(spaceID: String, filter: Filter = .all, focusedItemID: String? = nil, limit: Int = 50) {
        self.spaceID = spaceID
        self.filter = filter
        self.focusedItemID = focusedItemID
        self.limit = min(max(limit, 0), 50)
    }

    public func continuing(after createdAt: Double, id: String) -> Self {
        var request = self
        request.after = Position(createdAt: createdAt, id: id)
        return request
    }
}

public struct DepositedMemoryPage: Equatable, Sendable {
    public let items: [DepositedMemoryItem]
    public let focused: DepositedMemoryItem?
    public let next: MemoryPageRequest?

    public init(
        items: [DepositedMemoryItem],
        focused: DepositedMemoryItem? = nil,
        next: MemoryPageRequest? = nil
    ) {
        self.items = items
        self.focused = focused
        self.next = next
    }

    public static let empty = DepositedMemoryPage(items: [])
}
