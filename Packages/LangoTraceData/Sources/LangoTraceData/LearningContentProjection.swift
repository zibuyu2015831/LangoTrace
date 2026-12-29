import Foundation
import GRDB
import LangoTraceCore

/// A single read snapshot consumed by the three platform learning surfaces.
/// All values are detached from GRDB rows before crossing the async boundary.
public struct LearningContentProjection: Equatable, Sendable {
    public let entries: [LearningEntry]
    public let selectedEntry: LearningEntry?
    public let memoryItems: [MemoryItem]
    public let settingsCapabilities: [SettingsCapability]
    public let practiceReadiness: [String: Bool]
    public let practiceItemsByEntryID: [String: [PracticeItem]]
    public let renderingsByEntryID: [String: LearningRendering]

    public init(
        entries: [LearningEntry],
        selectedEntry: LearningEntry?,
        memoryItems: [MemoryItem],
        settingsCapabilities: [SettingsCapability],
        practiceReadiness: [String: Bool],
        practiceItemsByEntryID: [String: [PracticeItem]],
        renderingsByEntryID: [String: LearningRendering]
    ) {
        self.entries = entries
        self.selectedEntry = selectedEntry
        self.memoryItems = memoryItems
        self.settingsCapabilities = settingsCapabilities
        self.practiceReadiness = practiceReadiness
        self.practiceItemsByEntryID = practiceItemsByEntryID
        self.renderingsByEntryID = renderingsByEntryID
    }

    /// Settings capability rows are static projection data, so keep one source
    /// of truth for both the synchronous bridge and the async reader.
    public static let defaultSettingsCapabilities: [SettingsCapability] = [
        SettingsCapability(
            kind: .companion,
            status: .ready,
            summary: "settings.companion.summary",
            detail: "settings.companion.detail",
            nextRequirement: "settings.companion.nextRequirement"
        ),
        SettingsCapability(
            kind: .languageSpace,
            status: .ready,
            summary: "settings.languageSpace.summary",
            detail: "settings.languageSpace.detail",
            nextRequirement: "settings.languageSpace.nextRequirement"
        ),
        SettingsCapability(
            kind: .interfaceLanguage,
            status: .mockOnly,
            summary: "settings.interfaceLanguage.summary",
            detail: "settings.interfaceLanguage.detail",
            nextRequirement: "settings.interfaceLanguage.nextRequirement"
        ),
        SettingsCapability(
            kind: .appearance,
            status: .ready,
            summary: "settings.appearance.summary",
            detail: "settings.appearance.detail",
            nextRequirement: "settings.appearance.nextRequirement"
        ),
        SettingsCapability(
            kind: .aiProvider,
            status: .ready,
            summary: "settings.aiProvider.summary",
            detail: "settings.aiProvider.detail",
            nextRequirement: "settings.aiProvider.nextRequirement"
        ),
        SettingsCapability(
            kind: .sync,
            status: .unavailable,
            summary: "settings.sync.summary",
            detail: "settings.sync.detail",
            nextRequirement: "settings.sync.nextRequirement"
        ),
        SettingsCapability(
            kind: .localData,
            status: .ready,
            summary: "settings.localData.summary",
            detail: "settings.localData.detail",
            nextRequirement: "settings.localData.nextRequirement"
        ),
        SettingsCapability(
            kind: .privacy,
            status: .ready,
            summary: "settings.privacy.summary",
            detail: "settings.privacy.detail",
            nextRequirement: "settings.privacy.nextRequirement"
        ),
        SettingsCapability(
            kind: .importExport,
            status: .unavailable,
            summary: "settings.importExport.summary",
            detail: "settings.importExport.detail",
            nextRequirement: "settings.importExport.nextRequirement"
        ),
    ]
}

/// Reads the complete learning-surface projection in one SQLite read
/// transaction. The reader deliberately owns no mutable selection state and is
/// safe to call from an async task without crossing GRDB.Row values between
/// actors.
public struct LearningContentProjectionReader: @unchecked Sendable {
    private let databaseQueue: any DatabaseWriter
    private let diagnosticLogger: any DiagnosticLogging
    private let clock: @Sendable () -> Date

    public init(
        database: AppDatabase,
        diagnosticLogger: any DiagnosticLogging = DisabledDiagnosticLogger(),
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        databaseQueue = database.databaseQueue
        self.diagnosticLogger = diagnosticLogger
        self.clock = clock
    }

    public func load(spaceID: String) async throws -> LearningContentProjection {
        do {
            return try await databaseQueue.read { db in
                let entries = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT *
                    FROM entries
                    WHERE space_id = ? AND deleted_at IS NULL
                    ORDER BY created_at DESC
                    """,
                    arguments: [spaceID]
                ).map { row in
                    Self.entry(from: row, diagnosticLogger: diagnosticLogger, clock: clock)
                }

                let materials = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT lm.*
                    FROM learning_materials lm
                    JOIN entries e ON e.id = lm.entry_id
                    WHERE lm.space_id = ?
                      AND e.space_id = ?
                      AND lm.is_current = 1
                      AND lm.deleted_at IS NULL
                      AND e.deleted_at IS NULL
                    ORDER BY lm.created_at DESC, lm.id ASC
                    """,
                    arguments: [spaceID, spaceID]
                )

                let sentences = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT lms.*
                    FROM learning_material_sentences lms
                    JOIN learning_materials lm ON lm.id = lms.material_id
                    JOIN entries e ON e.id = lm.entry_id
                    WHERE lm.space_id = ?
                      AND e.space_id = ?
                      AND lm.is_current = 1
                      AND lm.deleted_at IS NULL
                      AND e.deleted_at IS NULL
                    ORDER BY lms.material_id ASC, lms.position ASC
                    """,
                    arguments: [spaceID, spaceID]
                )

                let sentencesByMaterialID = try Self.groupSentences(
                    sentences,
                    diagnosticLogger: diagnosticLogger,
                    clock: clock
                )
                var renderingsByEntryID: [String: LearningRendering] = [:]
                for material in materials {
                    let materialID: String = material["id"]
                    let entryID: String = material["entry_id"]
                    renderingsByEntryID[entryID] = LearningRendering(
                        id: materialID,
                        entryID: entryID,
                        targetText: material["learning_text"],
                        promptLabel: material["prompt_id"],
                        providerLabel: material["model_name"],
                        isMock: false,
                        sourceEntryBodyHash: material["source_entry_body_hash"],
                        sentences: sentencesByMaterialID[materialID, default: []]
                    )
                }

                let memoryItems = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT memory_candidates.*
                    FROM memory_candidates
                    JOIN entries ON entries.id = memory_candidates.entry_id
                    JOIN learning_materials ON learning_materials.id = memory_candidates.material_id
                    WHERE memory_candidates.space_id = ?
                      AND entries.space_id = ?
                      AND learning_materials.space_id = ?
                      AND learning_materials.entry_id = entries.id
                      AND entries.deleted_at IS NULL
                      AND learning_materials.deleted_at IS NULL
                      AND learning_materials.is_current = 1
                    ORDER BY memory_candidates.created_at DESC
                    """,
                    arguments: [spaceID, spaceID, spaceID]
                ).map(Self.memoryItem(from:))

                let practiceRows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT practice_candidates.*
                    FROM practice_candidates
                    JOIN entries ON entries.id = practice_candidates.entry_id
                    JOIN learning_materials ON learning_materials.id = practice_candidates.material_id
                    WHERE practice_candidates.space_id = ?
                      AND entries.space_id = ?
                      AND learning_materials.space_id = ?
                      AND learning_materials.entry_id = entries.id
                      AND entries.deleted_at IS NULL
                      AND learning_materials.deleted_at IS NULL
                      AND learning_materials.is_current = 1
                    ORDER BY practice_candidates.entry_id ASC, practice_candidates.created_at DESC
                    """,
                    arguments: [spaceID, spaceID, spaceID]
                )
                var practiceItemsByEntryID: [String: [PracticeItem]] = [:]
                for row in practiceRows {
                    let item = Self.practiceItem(
                        from: row,
                        diagnosticLogger: diagnosticLogger,
                        clock: clock
                    )
                    let entryID: String = row["entry_id"]
                    practiceItemsByEntryID[entryID, default: []].append(item)
                }

                let readinessRows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT e.id AS entry_id,
                           EXISTS(
                               SELECT 1 FROM practice_sessions ps
                               WHERE ps.entry_id = e.id
                                 AND ps.completed_recording_id IS NOT NULL
                           ) AS has_completed_recording
                    FROM entries e
                    JOIN learning_materials lm ON lm.entry_id = e.id
                        AND lm.deleted_at IS NULL
                        AND lm.is_current = 1
                        AND lm.space_id = ?
                    WHERE e.space_id = ? AND e.deleted_at IS NULL
                    """,
                    arguments: [spaceID, spaceID]
                )
                var practiceReadiness: [String: Bool] = [:]
                for row in readinessRows {
                    let entryID: String = row["entry_id"]
                    practiceReadiness[entryID] = (row["has_completed_recording"] as Int) != 0
                }

                let selectedEntry = entries.first
                return LearningContentProjection(
                    entries: entries,
                    selectedEntry: selectedEntry,
                    memoryItems: memoryItems,
                    settingsCapabilities: LearningContentProjection.defaultSettingsCapabilities,
                    practiceReadiness: practiceReadiness,
                    practiceItemsByEntryID: practiceItemsByEntryID,
                    renderingsByEntryID: renderingsByEntryID
                )
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let event = DiagnosticEvent(
                id: UUID().uuidString,
                name: .learningContentRepositoryReadFailed,
                domain: .dataStorage,
                level: .warning,
                outcome: .failed,
                attributes: [
                    .repositoryReadOperation("learningContentProjection"),
                    .errorCategory(String(describing: error)),
                ],
                createdAt: clock()
            )
            await diagnosticLogger.record(event)
            throw error
        }
    }
}

private extension LearningContentProjectionReader {
    struct VersionedStringList: Codable {
        var schemaVersion: Int
        var values: [String]
    }

    static func entry(
        from row: Row,
        diagnosticLogger: any DiagnosticLogging,
        clock: @escaping @Sendable () -> Date
    ) -> LearningEntry {
        LearningEntry(
            id: row["id"],
            spaceID: row["space_id"],
            title: row["title"],
            body: row["body"],
            source: StoredEnumDecoding.decode(
                EntrySource.self,
                from: row["source"],
                fallback: .typedText,
                context: "entries.source",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            scene: row["scene"],
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"])
        )
    }

    static func groupSentences(
        _ rows: [Row],
        diagnosticLogger _: any DiagnosticLogging,
        clock _: @escaping @Sendable () -> Date
    ) throws -> [String: [RenderingSentence]] {
        let decoder = JSONDecoder()
        var result: [String: [RenderingSentence]] = [:]
        for row in rows {
            let notes = try decoder.decode(
                VersionedStringList.self,
                from: Data((row["grammar_notes_json"] as String).utf8)
            ).values
            let materialID: String = row["material_id"]
            result[materialID, default: []].append(
                RenderingSentence(
                    id: row["id"],
                    translation: row["native_sentence"],
                    targetText: row["target_sentence"],
                    note: notes.joined(separator: "\n")
                )
            )
        }
        return result
    }

    static func memoryItem(from row: Row) -> MemoryItem {
        MemoryItem(
            id: row["id"],
            spaceID: row["space_id"],
            entryID: row["entry_id"],
            text: row["text"],
            note: row["explanation_native"]
        )
    }

    static func practiceItem(
        from row: Row,
        diagnosticLogger: any DiagnosticLogging,
        clock: @escaping @Sendable () -> Date
    ) -> PracticeItem {
        PracticeItem(
            id: row["id"],
            entryID: row["entry_id"],
            title: row["title"],
            kind: StoredEnumDecoding.decode(
                PracticeItem.Kind.self,
                from: row["kind"],
                fallback: .backTranslation,
                context: "practice_candidates.kind",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            summary: row["prompt_text"]
        )
    }
}
