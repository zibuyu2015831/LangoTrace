import Foundation
import GRDB
import LangoTraceCore

/// The visible conversation must be reloaded before requesting another deletion.
public struct CompanionDeletionConflict: Error, Sendable {}

/// Messages are append-only with suffix deletion. The last message ID distinguishes
/// a replacement tail even when its count and sequence match the old transcript.
public struct CompanionHistoryRevision: Sendable, Equatable {
    fileprivate let threadID: String
    fileprivate let lastMessageID: String?
    public let spaceID: String
    public let usesLearnerProfile: Bool

    /// Database IDs use SQLite BINARY equality. Swift String equality would
    /// treat canonically equivalent replacement messages as the old tail.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.threadID.utf8.elementsEqual(rhs.threadID.utf8),
              lhs.spaceID.utf8.elementsEqual(rhs.spaceID.utf8),
              lhs.usesLearnerProfile == rhs.usesLearnerProfile else { return false }
        switch (lhs.lastMessageID, rhs.lastMessageID) {
        case (nil, nil): return true
        case let (left?, right?): return left.utf8.elementsEqual(right.utf8)
        default: return false
        }
    }
}

public struct CompanionExtractionWindow: Sendable {
    public let revision: CompanionHistoryRevision
    public let messages: [CompanionMessage]
}

public struct CompanionReplyHistory: Sendable {
    public let revision: CompanionHistoryRevision
    public let summary: CompanionRollingSummary?
    public let messages: [CompanionMessage]
    public let needsSummaryFold: Bool
}

public extension GRDBCompanionRepository {
    /// Compute the fold decision against the same read snapshot as the summary
    /// and the tail. The caller owns the policy and must not re-enter the database.
    func replyHistory(
        threadID: String,
        recentLimit: Int,
        shouldFold: (_ count: Int, _ watermark: Int?) -> Bool
    ) throws -> CompanionReplyHistory {
        try writer.read { db in
            let revision = try Self.revision(db, threadID: threadID)
            let summary = try Self.loadRollingSummary(db, threadID: threadID)
            let watermark = summary?.coversThroughSequence
            let needsFold = try shouldFold(Self.messageCount(db, threadID: threadID), watermark)
            let messages: [CompanionMessage] = if needsFold {
                try Self.messages(db, threadID: threadID, after: watermark)
            } else {
                try Self.messageRows(
                    db, threadID: threadID, beforeSequence: nil, limit: max(0, recentLimit)
                ).reversed().compactMap(Self.message(from:))
            }
            return CompanionReplyHistory(
                revision: revision, summary: summary, messages: messages, needsSummaryFold: needsFold
            )
        }
    }

    /// Resolve exactly the contiguous selection the user saw. Never substitute
    /// newer messages from another window or silently skip deleted rows.
    func extractionWindow(
        threadID: String, spaceID: String, messageIDs: [String]
    ) throws -> CompanionExtractionWindow {
        guard let end = messageIDs.last, messageIDs.count <= CompanionMessagePage.size,
              StorageText.isBindable(threadID, spaceID, end)
        else {
            throw CompanionLoadFailure.unavailable
        }
        return try writer.read { db in
            let revision = try Self.revision(db, threadID: threadID)
            guard revision.spaceID.utf8.elementsEqual(spaceID.utf8),
                  let sequence = try Int.fetchOne(
                      db, sql: "SELECT sequence FROM companion_messages WHERE thread_id = ? AND id = ?",
                      arguments: [threadID, end]
                  )
            else { throw CompanionLoadFailure.unavailable }
            let messages = try Self.messageRows(
                db, threadID: threadID, beforeSequence: sequence == Int.max ? nil : sequence + 1,
                limit: messageIDs.count
            ).reversed().compactMap(Self.message(from:))
            guard messages.elementsEqual(messageIDs, by: { $0.id.utf8.elementsEqual($1.utf8) }) else {
                throw CompanionLoadFailure.unavailable
            }
            return CompanionExtractionWindow(revision: revision, messages: messages)
        }
    }

    func isCurrent(_ revision: CompanionHistoryRevision) throws -> Bool {
        try writer.read { db in
            try Self.revision(db, threadID: revision.threadID) == revision
        }
    }

    internal static func requireCurrent(
        _ expected: CompanionHistoryRevision?, threadID: String, in db: Database
    ) throws {
        guard StorageText.isBindable(threadID) else { throw CompanionMutationFailure.unavailable }
        guard let expected else { return }
        guard try revision(db, threadID: threadID) == expected else { throw CompanionMutationFailure.unavailable }
    }

    private static func revision(_ db: Database, threadID: String) throws -> CompanionHistoryRevision {
        guard StorageText.isBindable(threadID), let row = try Row.fetchOne(
            db,
            sql: """
            SELECT t.space_id, t.uses_learner_profile,
                   (SELECT m.id FROM companion_messages m
                    WHERE m.thread_id = t.id ORDER BY m.sequence DESC LIMIT 1) AS last_message_id
            FROM companion_threads t JOIN language_spaces s ON s.id = t.space_id
            WHERE t.id = ? AND s.deleted_at IS NULL
            """,
            arguments: [threadID]
        ) else { throw CompanionMutationFailure.unavailable }
        return CompanionHistoryRevision(
            threadID: threadID, lastMessageID: row["last_message_id"],
            spaceID: row["space_id"], usesLearnerProfile: row["uses_learner_profile"]
        )
    }

    /// Only the confirmed tail may be removed. Check and delete under one write lock.
    func deleteMessageAndSubsequent(
        messageID: String, threadID: String, in spaceID: String, expectingLastMessageID lastID: String
    ) throws {
        guard StorageText.isBindable(messageID) else { throw CompanionDeletionConflict() }
        try writer.write { db in
            try Self.requireTail(db, spaceID: spaceID, threadID: threadID, lastID: lastID)
            guard let sequence = try Int.fetchOne(
                db, sql: "SELECT sequence FROM companion_messages WHERE thread_id = ? AND id = ?",
                arguments: [threadID, messageID]
            ) else { throw CompanionDeletionConflict() }
            try Self.deleteSuffix(db, threadID: threadID, sequence: sequence)
        }
    }

    func clearThread(threadID: String, in spaceID: String, expectingLastMessageID lastID: String) throws {
        try writer.write { db in
            try Self.requireTail(db, spaceID: spaceID, threadID: threadID, lastID: lastID)
            try Self.clearThread(db, threadID: threadID)
        }
    }

    private static func requireTail(
        _ db: Database, spaceID: String, threadID: String, lastID: String
    ) throws {
        let current: CompanionHistoryRevision
        do {
            current = try revision(db, threadID: threadID)
        } catch CompanionMutationFailure.unavailable {
            throw CompanionDeletionConflict()
        }
        guard current.spaceID.utf8.elementsEqual(spaceID.utf8),
              let tail = current.lastMessageID, tail.utf8.elementsEqual(lastID.utf8)
        else { throw CompanionDeletionConflict() }
    }

    /// All messages of a thread, ordered by sequence.
    func messages(threadID: String) throws -> [CompanionMessage] {
        guard StorageText.isBindable(threadID) else { return [] }
        return try writer.read { db in
            try Self.messages(db, threadID: threadID, after: nil)
        }
    }

    private static func messages(_ db: Database, threadID: String, after watermark: Int?) throws -> [CompanionMessage] {
        var arguments: StatementArguments = [threadID]
        var boundary = ""
        if let watermark {
            boundary = "AND sequence > ?"
            arguments += [watermark]
        }
        let rows = try Row.fetchAll(
            db,
            sql: """
            SELECT id, thread_id, sequence, role, content, detected_language,
                   target_language_code, input_modality, audio_artifact_id, created_at
            FROM companion_messages
            WHERE thread_id = ? \(boundary)
            ORDER BY sequence ASC
            """,
            arguments: arguments
        )
        return rows.compactMap(Self.message(from:))
    }

    /// Returns the persisted message count without materializing message bodies.
    func messageCount(threadID: String) throws -> Int {
        guard StorageText.isBindable(threadID) else { return 0 }
        return try writer.read { db in try Self.messageCount(db, threadID: threadID) }
    }

    private static func messageCount(_ db: Database, threadID: String) throws -> Int {
        try Int.fetchOne(
            db,
            sql: "SELECT COUNT(*) FROM companion_messages WHERE thread_id = ?",
            arguments: [threadID]
        ) ?? 0
    }

    /// Returns the newest `limit` messages in the same ascending sequence order
    /// as `messages(threadID:)`. The SQL reads the tail first so callers that
    /// only need the provider context avoid materializing older message bodies.
    func recentMessages(threadID: String, limit: Int) throws -> [CompanionMessage] {
        guard limit > 0, StorageText.isBindable(threadID) else { return [] }
        return try writer.read { db in
            try Self.messageRows(db, threadID: threadID, beforeSequence: nil, limit: limit)
                .reversed().compactMap(Self.message(from:))
        }
    }

    /// One indexed read supplies both the page and its boundary, even during concurrent appends.
    func messagePage(
        threadID: String,
        beforeSequence: Int? = nil,
        limit: Int = CompanionMessagePage.size
    ) throws -> CompanionMessagePage {
        guard limit > 0, StorageText.isBindable(threadID) else {
            return CompanionMessagePage(messages: [], hasEarlierMessages: false)
        }
        let size = min(limit, CompanionMessagePage.size)
        let rows = try writer.read { db in
            try Self.messageRows(db, threadID: threadID, beforeSequence: beforeSequence, limit: size + 1)
        }
        return CompanionMessagePage(
            messages: rows.prefix(size).reversed().compactMap(Self.message(from:)),
            hasEarlierMessages: rows.count > size
        )
    }

    private static func messageRows(
        _ db: Database, threadID: String, beforeSequence: Int?, limit: Int
    ) throws -> [Row] {
        var arguments: StatementArguments = [threadID]
        var boundary = ""
        if let beforeSequence {
            boundary = "AND sequence < ?"
            arguments += [beforeSequence]
        }
        arguments += [limit]
        return try Row.fetchAll(
            db,
            sql: """
            SELECT id, thread_id, sequence, role, content, detected_language,
                   target_language_code, input_modality, audio_artifact_id, created_at
            FROM companion_messages
            WHERE thread_id = ? \(boundary)
            ORDER BY sequence DESC
            LIMIT ?
            """,
            arguments: arguments
        )
    }

    /// Loads the thread's rolling summary, or nil when none is stored / it was
    /// invalidated (any of the three columns NULL ⇒ no usable summary).
    func loadRollingSummary(threadID: String) throws -> CompanionRollingSummary? {
        guard StorageText.isBindable(threadID) else { return nil }
        return try writer.read { db in try Self.loadRollingSummary(db, threadID: threadID) }
    }

    private static func loadRollingSummary(_ db: Database, threadID: String) throws -> CompanionRollingSummary? {
        guard let row = try Row.fetchOne(
            db,
            sql: """
            SELECT rolling_summary, summary_covers_through_sequence, summary_updated_at
            FROM companion_threads WHERE id = ?
            """,
            arguments: [threadID]
        ) else { return nil }
        let text: String? = row["rolling_summary"]
        let covers: Int? = row["summary_covers_through_sequence"]
        let updatedAt: Double? = row["summary_updated_at"]
        guard let text, let covers, let updatedAt else { return nil }
        return CompanionRollingSummary(
            text: text,
            coversThroughSequence: covers,
            updatedAt: Date(timeIntervalSince1970: updatedAt)
        )
    }

    internal static func message(from row: Row) -> CompanionMessage? {
        guard
            let role = CompanionMessageRole(rawValue: row["role"]),
            let modality = CompanionInputModality(rawValue: row["input_modality"])
        else { return nil }
        return CompanionMessage(
            id: row["id"],
            threadID: row["thread_id"],
            sequence: row["sequence"],
            role: role,
            content: row["content"],
            detectedLanguage: row["detected_language"],
            targetLanguageCode: row["target_language_code"],
            inputModality: modality,
            audioArtifactID: row["audio_artifact_id"],
            createdAt: Date(timeIntervalSince1970: row["created_at"])
        )
    }
}
