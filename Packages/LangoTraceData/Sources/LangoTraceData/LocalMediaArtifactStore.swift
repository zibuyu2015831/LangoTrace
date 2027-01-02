import Foundation
import LangoTraceCore

public enum LocalMediaArtifactStoreError: Error, Equatable, Sendable {
    case validationFailed(AIProviderValidationErrorCategory)
    case metadataFileMismatch(MediaArtifactInvalidationReason)
}

public struct LocalMediaArtifactStore: LocalMediaArtifactStoring, Sendable {
    private let repository: any MediaArtifactRepository
    private let fileStore: LocalMediaArtifactFileStore
    private let audioFileValidator: any TTSAudioFileValidating
    private let clock: @Sendable () -> Date

    public init(
        repository: any MediaArtifactRepository,
        fileStore: LocalMediaArtifactFileStore,
        audioFileValidator: any TTSAudioFileValidating,
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.repository = repository
        self.fileStore = fileStore
        self.audioFileValidator = audioFileValidator
        self.clock = clock
    }

    public func ttsAudioArtifact(for key: TTSAudioArtifactKey) async throws -> MediaArtifactLookupResult {
        let lookup = try await repository.ttsAudioArtifactMetadata(for: key)
        return try await verifiedLookup(lookup)
    }

    public func practiceRecordingArtifact(for key: PracticeRecordingArtifactKey) async throws -> MediaArtifactLookupResult {
        let lookup = try await repository.practiceRecordingArtifactMetadata(for: key)
        return try await verifiedLookup(lookup)
    }

    private func verifiedLookup(_ lookup: MediaArtifactLookupResult) async throws -> MediaArtifactLookupResult {
        guard case let .hit(artifact) = lookup else {
            return lookup
        }

        // Hit validation only compares the cheap byte size; the content hash is
        // verified once at staging-write / commit time instead of on every lookup.
        guard let byteSize = try fileStore.fileByteSize(relativePath: artifact.relativeFilePath) else {
            try await invalidate(artifact, reason: .fileMissing)
            return .invalidated(.fileMissing)
        }
        guard byteSize == artifact.byteSize else {
            try await invalidate(artifact, reason: .contentMismatch)
            return .invalidated(.contentMismatch)
        }
        return .hit(artifact)
    }

    public func commitTTSAudioArtifact(_ input: TTSAudioArtifactCommitInput) async throws -> MediaArtifact {
        if case let .hit(existing) = try await ttsAudioArtifact(for: input.key) {
            _ = try fileStore.deleteFile(relativePath: input.stagedFile.relativeStagingPath)
            return existing
        }

        let validation = await audioFileValidator.validateTTSAudioFile(
            TTSAudioFileValidationInput(
                stagedFile: input.stagedFile,
                declaredFormat: input.key.outputFormat,
                mimeType: input.mimeType,
                byteSizeLimit: 25_000_000
            )
        )
        guard validation.status == .succeeded else {
            _ = try fileStore.deleteFile(relativePath: input.stagedFile.relativeStagingPath)
            if case let .failed(category) = validation.status {
                throw LocalMediaArtifactStoreError.validationFailed(category)
            }
            throw LocalMediaArtifactStoreError.validationFailed(.invalidResponse)
        }

        let commitInput = TTSAudioArtifactCommitInput(
            key: input.key,
            languageSpaceID: input.languageSpaceID,
            owner: input.owner,
            stagedFile: input.stagedFile,
            mimeType: input.mimeType,
            durationSeconds: validation.metadata?.durationSeconds ?? input.durationSeconds,
            createdAt: input.createdAt
        )
        let reservation = try await repository.reserveTTSAudioArtifact(commitInput)
        let artifact = reservation.artifact
        do {
            if try fileStore.fileByteSize(relativePath: artifact.relativeFilePath) != nil {
                _ = try fileStore.deleteFile(relativePath: input.stagedFile.relativeStagingPath)
            } else {
                try fileStore.moveStagedFile(input.stagedFile, to: artifact.relativeFilePath)
            }
            try await repository.markArtifactFileReady(artifactID: artifact.id, at: input.createdAt)
            return artifact
        } catch {
            if reservation.wasCreated {
                _ = try? fileStore.deleteFile(relativePath: artifact.relativeFilePath)
                try await repository.deleteArtifactMetadata(artifactIDs: [artifact.id])
            } else {
                _ = try? fileStore.deleteFile(relativePath: input.stagedFile.relativeStagingPath)
            }
            throw error
        }
    }

    public func commitPracticeRecordingArtifact(_ input: PracticeRecordingArtifactCommitInput) async throws -> MediaArtifact {
        let stagingPath = input.stagedFile.relativeStagingPath
        let parts = stagingPath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == "staging", !parts[1].isEmpty, parts[1] != ".", parts[1] != ".." else {
            throw MediaArtifactRepositoryError.commitFailed
        }
        let reservation = try await repository.reservePracticeRecordingArtifact(input)
        let artifact = reservation.artifact
        guard reservation.wasCreated else {
            // An in-flight reservation belongs to its writer. Only a completed,
            // matching recording can be replayed as an idempotent commit.
            guard case let .hit(existing) = try await practiceRecordingArtifact(for: input.key),
                  existing.id.utf8.elementsEqual(artifact.id.utf8)
            else { throw MediaArtifactRepositoryError.commitFailed }
            _ = try fileStore.deleteFile(relativePath: stagingPath)
            return existing
        }

        var moved = false
        do {
            try fileStore.moveStagedFile(input.stagedFile, to: artifact.relativeFilePath, replacingExisting: false)
            moved = true
            guard try fileStore.fileByteSize(relativePath: artifact.relativeFilePath) == artifact.byteSize else {
                throw MediaArtifactRepositoryError.commitFailed
            }
            try await repository.markArtifactFileReady(artifactID: artifact.id, at: input.createdAt)
            return artifact
        } catch {
            if moved {
                _ = try? fileStore.deleteFile(relativePath: artifact.relativeFilePath)
            }
            try await repository.deleteArtifactMetadata(artifactIDs: [artifact.id])
            throw error
        }
    }

    public func invalidateArtifacts(_ request: MediaArtifactInvalidationRequest) async throws {
        try await repository.invalidateArtifacts(request)
    }

    public func cleanupArtifacts(_ request: MediaArtifactCleanupRequest) async throws -> MediaArtifactCleanupResult {
        let artifacts = try await repository.artifactsForCleanup(request)
        var deletedFiles = 0
        var failedFiles = 0
        var reclaimedBytes: Int64 = 0
        var deletedArtifactIDs: [String] = []

        for artifact in artifacts {
            do {
                let reclaimed = try fileStore.deleteFile(relativePath: artifact.relativeFilePath)
                if reclaimed > 0 {
                    deletedFiles += 1
                }
                reclaimedBytes += reclaimed
                deletedArtifactIDs.append(artifact.id)
            } catch {
                failedFiles += 1
            }
        }

        if !deletedArtifactIDs.isEmpty {
            try await repository.deleteArtifactMetadata(artifactIDs: deletedArtifactIDs)
        }
        // Staging names carry no owner, space or artifact type.
        if request.languageSpaceID == nil, request.owner == nil, request.artifactType == nil {
            let pendingIDs = try await repository.pendingPracticeRecordingIDs()
            let staging = try fileStore.removeStagingFiles(preservingRecordingIDs: pendingIDs)
            deletedFiles += staging.deletedFileCount
            reclaimedBytes += staging.reclaimedBytes
            failedFiles += staging.failedFileCount
        }
        return MediaArtifactCleanupResult(
            deletedArtifactCount: deletedArtifactIDs.count,
            deletedFileCount: deletedFiles,
            reclaimedBytes: reclaimedBytes,
            failedFileCount: failedFiles
        )
    }
}

private extension LocalMediaArtifactStore {
    func invalidate(_ artifact: MediaArtifact, reason _: MediaArtifactInvalidationReason) async throws {
        try await repository.invalidateArtifact(artifactID: artifact.id, at: clock())
    }
}
