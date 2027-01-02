#if os(macOS) || os(iOS)
    import CoreTransferable
    import Foundation
    import LangoTraceCore
    import SwiftUI
    import Synchronization
    import UniformTypeIdentifiers

    public enum PortableTransferFailure: Error, Equatable {
        case wrongSpace, tooLarge, read, invalid, save, merge, previewChanged, unavailable, wrongMode, languageMismatch

        public init(_ reason: ImportRejectionReason) {
            switch reason {
            case .languageMismatch: self = .languageMismatch
            case .wrongTransferMode: self = .wrongMode
            case .previewChanged: self = .previewChanged
            case .destinationUnavailable: self = .unavailable
            case .checksumMismatch, .malformed, .unsupportedFormatVersion: self = .invalid
            }
        }
    }

    struct PortableTransferFile: Transferable {
        static let byteLimit = PortableTransferTarget.fileByteLimit
        let data: Data

        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation(exportedContentType: .json) { $0.data }
        }

        static func readSelection(_ urls: [URL]) async throws -> Data {
            guard urls.count == 1, let url = urls.first else { throw PortableTransferFailure.read }
            return try await read(url)
        }

        static func read(_ url: URL, limit: Int = byteLimit) async throws -> Data {
            try Task.checkCancellation()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let metadata = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard metadata.isRegularFile == true else { throw PortableTransferFailure.read }
            guard (metadata.fileSize ?? 0) <= limit else { throw PortableTransferFailure.tooLarge }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var data = Data()
            while let chunk = try handle.read(upToCount: min(64 * 1024, limit - data.count + 1)), !chunk.isEmpty {
                try Task.checkCancellation()
                guard chunk.count <= limit - data.count else { throw PortableTransferFailure.tooLarge }
                data.append(chunk)
            }
            return data
        }
    }

    extension ImportResult {
        var added: Int { importedEntries + importedMemories + importedReadingDocuments }
        var skipped: Int { skippedEntries + skippedMemories + skippedReadingDocuments }
        var hasAdditions: Bool { added > 0 }
    }

    extension PortableTransferMode {
        var exportName: String {
            switch self {
            case .sameSpace: "LangoTrace.json"
            case .deviceMigration: "LangoTrace-Migration.json"
            case .migrationWithReviews: "LangoTrace-Migration-Reviews.json"
            }
        }

        var exportDetailKey: String {
            includesReviewProgress ? "transfer.reviewExport" : "transfer.exportDetail"
        }

        var confirmationDetailKey: String {
            includesReviewProgress ? "transfer.reviewMerge" : "transfer.mergeDetail"
        }
    }

    @MainActor
    final class PortableTransferStore: ObservableObject {
        enum Phase: Equatable {
            case idle, preparing, saving, reading, importing, cancelling, cancelled
            case exported(PortableTransferMode)
            case preview(ImportResult)
            case imported(added: Int, skipped: Int)
            case failed(PortableTransferFailure)

            var allowsNewOperation: Bool {
                switch self {
                case .idle, .exported, .imported, .failed, .cancelled: true
                case let .preview(estimate): !estimate.hasAdditions
                default: false
                }
            }
        }

        @Published private(set) var phase: Phase = .idle
        private(set) var exportFile: PortableTransferFile?
        @Published private(set) var mode: PortableTransferMode = .sameSpace
        private let spaceID: String
        private let languages: TransferLanguages?
        private var target: PortableTransferTarget { PortableTransferTarget(spaceID: spaceID, mode: mode) }
        private var pendingImport: PortableTransferPlan?
        private var generation = 0
        private var operation: Task<Void, Never>?

        init(spaceID: String, languages: TransferLanguages? = nil) {
            self.spaceID = spaceID
            self.languages = languages
        }

        var canStartTransfer: Bool { operation == nil && phase.allowsNewOperation }

        func setMigration(_ enabled: Bool) {
            guard mode.isMigration != enabled else { return }
            selectMode(enabled ? .deviceMigration : .sameSpace)
        }

        func setReviewProgress(_ enabled: Bool) {
            guard mode.isMigration else { return }
            selectMode(enabled ? .migrationWithReviews : .deviceMigration)
        }

        func selectMode(_ mode: PortableTransferMode) {
            guard canStartTransfer, mode != self.mode else { return }
            reset()
            self.mode = mode
        }

        /// Reserve the handle synchronously, before SwiftUI can deliver a second tap.
        @discardableResult
        func startOperation(_ perform: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
            guard operation == nil else { return nil }
            let token = generation
            let task = Task {
                guard generation == token else { return }
                await perform()
                if generation == token { operation = nil }
            }
            operation = task
            return task
        }

        func cancelOperation() {
            guard let operation else { return }
            switch phase {
            case .preparing, .reading, .importing:
                // A commit may already have succeeded. Keep the panel locked until we know.
                phase = .cancelling
                operation.cancel()
            default:
                break
            }
        }

        func reset() {
            operation?.cancel()
            clear(to: .idle)
        }

        private func clear(to next: Phase) {
            generation += 1
            operation = nil
            mode = .sameSpace
            exportFile = nil
            pendingImport = nil
            phase = next
        }

        func prepareExport(using actions: PortableTransferActions, limit: Int = PortableTransferFile.byteLimit) async {
            guard !Task.isCancelled, phase.allowsNewOperation else { return }
            let token = generation
            phase = .preparing
            let request = PortableTransferTarget(spaceID: spaceID, mode: mode, exportByteLimit: limit)
            let buffer = Mutex(Data())
            do {
                try await actions.export(request) { chunk in
                    try Task.checkCancellation()
                    try buffer.withLock { data in
                        guard chunk.count <= request.exportByteLimit - data.count else {
                            throw PortableTransferFailure.tooLarge
                        }
                        data.append(chunk)
                    }
                }
                try Task.checkCancellation()
                guard generation == token else { return }
                exportFile = PortableTransferFile(data: buffer.withLock { $0 })
                phase = .saving
            } catch {
                fail(error, token: token, fallback: .save)
            }
        }

        func cancelExport() {
            guard phase == .saving else { return }
            reset()
        }

        func finishExport(success: Bool) {
            guard phase == .saving else { return }
            exportFile = nil
            let savedMode = mode
            if success, mode.includesReviewProgress { mode = .deviceMigration }
            phase = success ? .exported(savedMode) : .failed(.save)
        }

        func preview(using actions: PortableTransferActions, read: @Sendable () async throws -> Data) async {
            guard !Task.isCancelled, phase.allowsNewOperation else { return }
            let token = generation
            phase = .reading
            var failure: PortableTransferFailure = .read
            do {
                let data = try await read()
                try Task.checkCancellation()
                guard generation == token else { return }
                failure = .invalid
                let plan = try await actions.prepare(data, target)
                try Task.checkCancellation()
                guard generation == token else { return }
                let estimate = try checkedEstimate(plan.preview)
                pendingImport = estimate.hasAdditions ? plan : nil
                phase = .preview(estimate)
            } catch {
                fail(error, token: token, fallback: failure)
            }
        }

        private func checkedEstimate(_ summary: ImportPreview) throws -> ImportResult {
            guard summary.includesReviewProgress == mode.includesReviewProgress else {
                throw PortableTransferFailure.wrongMode
            }
            switch mode {
            case .sameSpace:
                guard summary.languages == nil else { throw PortableTransferFailure.wrongMode }
                guard summary.spaceID.utf8.elementsEqual(spaceID.utf8) else {
                    throw PortableTransferFailure.wrongSpace
                }
            case .deviceMigration, .migrationWithReviews:
                guard let languages, summary.languages == languages else {
                    throw PortableTransferFailure.languageMismatch
                }
            }
            guard let estimate = summary.estimate else { throw PortableTransferFailure.unavailable }
            return estimate
        }

        func confirm() async -> Bool {
            guard case .preview = phase, let plan = pendingImport else { return false }
            let token = generation
            pendingImport = nil
            phase = .importing
            do {
                try Task.checkCancellation()
                let result = try await plan.confirm()
                guard token == generation else { return true }
                if mode.includesReviewProgress { mode = .deviceMigration }
                phase = .imported(
                    added: result.added,
                    skipped: result.skipped
                )
                return true
            } catch {
                fail(error, token: token, fallback: .merge)
                return false
            }
        }

        private func fail(_ error: any Error, token: Int, fallback: PortableTransferFailure) {
            guard token == generation else { return }
            if error is CancellationError || Task.isCancelled {
                clear(to: phase == .cancelling ? .cancelled : .idle)
            } else {
                phase = .failed(error as? PortableTransferFailure ?? fallback)
            }
        }
    }
#endif
