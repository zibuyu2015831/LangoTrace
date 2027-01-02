import Foundation
import GRDB
import LangoTraceCore

/// Repair only this session's interrupted App recordings. No directory scan,
/// microphone access, playback, or change to session completion is involved.
public struct PracticeRecordingRecovery: Sendable {
    private let files: LocalMediaArtifactFileStore
    private let before: Date
    private let maxByteSize: Int64

    public init(fileStore: LocalMediaArtifactFileStore, before: Date, maxByteSize: Int64) {
        files = fileStore
        self.before = before
        self.maxByteSize = maxByteSize
    }

    struct Candidate: Sendable, Equatable {
        let artifactID: String
        let recordingID: String
        let path: String
        let size: Int64
        let hash: String
        let attempt: Int

        var staging: String { "staging/\(recordingID).m4a" }
    }

    func candidates(for sessionID: String, in db: Database, artifactID: String? = nil) throws -> [Candidate] {
        var arguments: StatementArguments = [sessionID, before.timeIntervalSince1970, maxByteSize]
        if let artifactID { arguments += [artifactID] }
        let rows = try Row.fetchAll(
            db,
            sql: """
            SELECT m.id, r.id AS recording_id, m.relative_file_path, m.byte_size, m.content_hash, r.attempt_number
            FROM practice_recordings r
            JOIN media_artifacts m ON m.id = r.media_artifact_id
            JOIN practice_recording_artifacts p ON p.artifact_id = m.id AND p.recording_id = r.id
            JOIN practice_sessions s ON s.id = r.session_id AND s.id = p.session_id
            JOIN language_spaces l ON l.id = s.language_space_id
            JOIN learning_materials lm ON lm.id = s.learning_material_id AND lm.space_id = l.id
            JOIN entries e ON e.id = lm.entry_id AND e.id = s.entry_id AND e.space_id = l.id
            WHERE r.session_id = ? AND r.status = 'pending' AND r.created_at < ?
              AND m.created_at = r.created_at AND m.byte_size BETWEEN 1 AND ?
              AND r.invalidated_at IS NULL AND m.invalidated_at IS NULL
              AND r.language_space_id = l.id AND m.language_space_id = l.id
              AND m.artifact_type = 'shadowingRecording' AND m.derivation_kind = 'practiceRecording'
              AND m.owner_type = 'practiceSession' AND m.owner_id = s.id
              AND p.attempt_number = r.attempt_number AND m.byte_size = r.byte_size
              AND m.content_hash = p.content_hash AND m.content_hash = r.content_hash
              AND p.target_language_code = s.target_language_code AND p.target_text_hash = s.target_text_hash
              AND p.recording_format = 'm4a' AND m.mime_type = 'audio/mp4'
              AND p.target_language_code NOT GLOB '*[^a-zA-Z0-9_-]*' AND length(p.target_language_code) > 0
              AND m.relative_file_path = 'shadowingRecording/' || p.target_language_code || '/' || m.id || '.m4a'
              AND s.soft_deleted_at IS NULL AND l.deleted_at IS NULL
              AND e.deleted_at IS NULL AND lm.deleted_at IS NULL AND lm.is_current = 1
              \(artifactID == nil ? "" : "AND m.id = ?")
            """,
            arguments: arguments
        )
        return rows.compactMap { row in
            let id: String = row["id"]
            let recordingID: String = row["recording_id"]
            guard UUID(uuidString: id)?.uuidString == id,
                  UUID(uuidString: recordingID)?.uuidString == recordingID else { return nil }
            return Candidate(
                artifactID: id, recordingID: recordingID, path: row["relative_file_path"],
                size: row["byte_size"], hash: row["content_hash"], attempt: row["attempt_number"]
            )
        }
    }

    func recover(
        _ pending: [Candidate], sessionID: String, writer: any DatabaseWriter, now: Date
    ) async throws {
        for candidate in pending {
            try Task.checkCancellation()
            do {
                guard let verified = try verify(candidate) else { continue }
                try Task.checkCancellation()
                try await writer.write { db in
                    let current = try candidates(for: sessionID, in: db, artifactID: candidate.artifactID)
                    guard current.first == candidate,
                          try stamp(for: verified.source) == verified.stamp else { return }
                    if verified.source == candidate.staging {
                        guard try stamp(for: candidate.path) == nil else { return }
                        let staged = MediaArtifactStagedFileReference(
                            relativeStagingPath: candidate.staging,
                            byteSize: candidate.size, contentHash: candidate.hash
                        )
                        try files.moveStagedFile(staged, to: candidate.path, replacingExisting: false)
                    }
                    try GRDBMediaArtifactRepository.markFileReady(artifactID: candidate.artifactID, at: now, in: db)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A failed transaction leaves the verified file in place for a
                // future reopen. Do not block other recordings or report success.
                continue
            }
        }
    }
}

private extension PracticeRecordingRecovery {
    struct Stamp: Equatable, Sendable {
        let device: UInt64
        let inode: UInt64
        let size: Int64
        let modified: Date
    }

    func verify(_ candidate: Candidate) throws -> (source: String, stamp: Stamp)? {
        let destination = try stamp(for: candidate.path)
        let source = destination == nil ? candidate.staging : candidate.path
        guard let stamp = try destination ?? stamp(for: source), stamp.size == candidate.size,
              let info = try files.fileInfo(relativePath: source),
              info.byteSize == candidate.size, info.contentHash == candidate.hash else { return nil }
        return (source, stamp)
    }

    /// Refuse redirects, including a symlink in a parent of a missing destination.
    func stamp(for relativePath: String) throws -> Stamp? {
        var url = files.rootDirectory
        let components = relativePath.split(separator: "/")
        for (index, component) in components.enumerated() {
            url.appendPathComponent(String(component))
            let attributes: [FileAttributeKey: Any]
            do {
                attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            } catch CocoaError.fileReadNoSuchFile {
                return nil
            }
            let type = attributes[.type] as? FileAttributeType
            if index < components.count - 1 {
                guard type == .typeDirectory else { throw LocalMediaArtifactFileStoreError.unsafeRelativePath }
                continue
            }
            guard type == .typeRegular,
                  let device = attributes[.systemNumber] as? NSNumber,
                  let inode = attributes[.systemFileNumber] as? NSNumber,
                  let size = attributes[.size] as? NSNumber,
                  let modified = attributes[.modificationDate] as? Date
            else { throw LocalMediaArtifactFileStoreError.unsafeRelativePath }
            return Stamp(
                device: device.uint64Value, inode: inode.uint64Value, size: size.int64Value, modified: modified
            )
        }
        return nil
    }
}
