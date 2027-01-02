import Foundation
import GRDB
import LangoTraceCore

extension GRDBCompanionRepository {
    /// Appends a user + assistant turn atomically. If either insert fails, the
    /// writer transaction rolls back both rows so a successful send never leaves
    /// an orphaned user message.
    @discardableResult
    public func appendTurn(
        threadID: String,
        userInput: String,
        assistantText: String,
        detectedLanguage: String? = nil,
        targetLanguageCode: String,
        expecting revision: CompanionHistoryRevision? = nil,
        now: Date = Date()
    ) throws -> (user: CompanionMessage, assistant: CompanionMessage) {
        try writer.write { db in
            try Self.requireCurrent(revision, threadID: threadID, in: db)
            let firstSequence = try (Int.fetchOne(
                db,
                sql: "SELECT MAX(sequence) FROM companion_messages WHERE thread_id = ?",
                arguments: [threadID]
            ).map { $0 + 1 }) ?? 0
            let user = CompanionMessage(
                id: UUID().uuidString,
                threadID: threadID,
                sequence: firstSequence,
                role: .user,
                content: userInput,
                detectedLanguage: detectedLanguage,
                targetLanguageCode: targetLanguageCode,
                inputModality: .text,
                audioArtifactID: nil,
                createdAt: now
            )
            let assistant = CompanionMessage(
                id: UUID().uuidString,
                threadID: threadID,
                sequence: firstSequence + 1,
                role: .assistant,
                content: assistantText,
                detectedLanguage: nil,
                targetLanguageCode: targetLanguageCode,
                inputModality: .text,
                audioArtifactID: nil,
                createdAt: now
            )
            try insertMessage(user, in: db)
            try insertMessage(assistant, in: db)
            return (user, assistant)
        }
    }

    func insertMessage(_ message: CompanionMessage, in db: Database) throws {
        try StorageText.requireBindable(
            message.id, message.threadID, message.content, message.detectedLanguage, message.targetLanguageCode
        )
        try db.execute(
            sql: """
            INSERT INTO companion_messages
            (id, thread_id, sequence, role, content, detected_language, target_language_code,
             input_modality, audio_artifact_id, sync_policy, backup_policy, export_policy, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, NULL, 'localOnly', 'includedInSystemBackup', 'includedByDefault', ?)
            """,
            arguments: [
                message.id, message.threadID, message.sequence, message.role.rawValue,
                message.content, message.detectedLanguage, message.targetLanguageCode,
                message.inputModality.rawValue, message.createdAt.timeIntervalSince1970,
            ]
        )
    }
}
