import Foundation
import GRDB
import LangoTraceCore

/// The text is the request snapshot, never another persisted copy of the user's content.
/// Validate against the writer's view before replacing any material or derived rows.
struct LearningResultCommit {
    let sourceText: String
    let summary: LearningMaterialOperationSummary

    func validate(entry: LearningEntry, material: LearningMaterial? = nil, db: Database) throws {
        let kind: LearningMaterialOperationKind = material == nil ? .generate : .analyze
        guard summary.kind == kind, summary.status == .succeeded,
              summary.entryID.utf8.elementsEqual(entry.id.utf8),
              StorageText.isBindable(summary.operationID.rawValue, summary.materialID),
              StorageText.hasContent(summary.operationID.rawValue)
        else { throw LearningContentRepositoryError.staleOperation }
        if let material {
            guard material.isCurrent,
                  material.spaceID.utf8.elementsEqual(entry.spaceID.utf8),
                  summary.materialID?.utf8.elementsEqual(material.id.utf8) == true
            else { throw LearningContentRepositoryError.staleOperation }
        } else if summary.materialID != nil {
            throw LearningContentRepositoryError.staleOperation
        }

        // A completion can be the first write. An existing operation must be
        // open and belong to this entry and task, even across multiple windows.
        guard let state = try Row.fetchOne(db, sql: """
        SELECT o.status, o.entry_id, o.operation_kind
        FROM language_spaces s
        LEFT JOIN learning_material_operations o ON o.operation_id = ?
        WHERE s.id = ? AND s.deleted_at IS NULL
        """, arguments: [summary.operationID.rawValue, entry.spaceID])
        else { throw LearningContentRepositoryError.staleOperation }
        if let status = state["status"] as String? {
            if status == LearningMaterialOperationStatus.cancelled.rawValue {
                throw LearningContentRepositoryError.operationCancelled
            }
            guard status == LearningMaterialOperationStatus.started.rawValue,
                  (state["entry_id"] as String).utf8.elementsEqual(entry.id.utf8),
                  state["operation_kind"] as String == kind.rawValue
            else { throw LearningContentRepositoryError.staleOperation }
        }

        let current = (material?.learningText ?? entry.body).trimmingCharacters(in: .whitespacesAndNewlines)
        guard current.utf8.elementsEqual(sourceText.utf8) else { throw LearningContentRepositoryError.staleOperation }
    }
}
