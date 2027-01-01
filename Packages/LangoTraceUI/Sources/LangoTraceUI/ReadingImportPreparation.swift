import Foundation
import LangoTraceCore

typealias ReadingFileImportLoader = @Sendable (
    URL,
    String,
    ReadingImportPreflightLimits
) async throws -> ReadingImportPreflightResult

enum ReadingImportPreparation {
    static func paste(
        title: String, body: String, space: LanguageSpacePreview
    ) throws -> ReadingInlineDocumentImportInput {
        let result = ReadingImportPreflight.evaluatePastedText(
            body,
            limits: .verticalSliceDefaults
        )
        guard result.decision == .accept,
              let adapter = ReadingImportFormatRegistry.verticalSliceDefaults().adapter(for: .pastedText)
        else {
            throw ReadingLibraryStoreError.preflightRejected
        }

        return ReadingInlineDocumentImportInput(
            spaceID: space.id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? String(body.prefix(40))
                : title.trimmingCharacters(in: .whitespacesAndNewlines),
            body: body,
            sourceFormat: adapter.sourceFormat,
            adapterID: adapter.id,
            adapterVersion: adapter.version,
            targetLanguageCode: space.targetLanguageCode,
            originalFilename: nil,
            originalFileExtension: nil,
            originalMimeType: "text/plain",
            originalUTI: "public.plain-text",
            originalByteSize: Data(body.utf8).count
        )
    }

    static func file(
        url: URL, space: LanguageSpacePreview, loader: @escaping ReadingFileImportLoader
    ) async throws -> ReadingInlineDocumentImportInput {
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            return try await prepareFile(url: url, space: space, loader: loader)
        }
        return try await withTaskCancellationHandler(operation: {
            try await task.value
        }, onCancel: {
            task.cancel()
        })
    }

    private static func prepareFile(
        url: URL, space: LanguageSpacePreview, loader: ReadingFileImportLoader
    ) async throws -> ReadingInlineDocumentImportInput {
        let hasScopedAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasScopedAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let values = try url.resourceValues(forKeys: [.fileSizeKey, .nameKey, .typeIdentifierKey])
        let filename = values.name ?? url.lastPathComponent
        let byteSize = values.fileSize ?? 0
        let metadata = ReadingImportPreflight.evaluateFileMetadata(
            filename: filename,
            byteSize: byteSize,
            limits: .verticalSliceDefaults
        )
        guard metadata.decision == .accept, metadata.shouldReadFileBody,
              let adapter = ReadingImportPreflight.textFileAdapter(for: filename)
        else {
            throw ReadingLibraryStoreError.preflightRejected
        }

        try Task.checkCancellation()
        let decoded = try await loader(url, filename, .verticalSliceDefaults)
        try Task.checkCancellation()
        guard decoded.decision == .accept, let body = decoded.text else {
            throw ReadingLibraryStoreError.preflightRejected
        }

        let sourceFormat = adapter.sourceFormat
        let fallbackUTI = sourceFormat == .markdown
            ? "net.daringfireball.markdown"
            : "public.plain-text"
        return ReadingInlineDocumentImportInput(
            spaceID: space.id,
            title: url.deletingPathExtension().lastPathComponent,
            body: body,
            sourceFormat: sourceFormat,
            adapterID: adapter.id,
            adapterVersion: adapter.version,
            targetLanguageCode: space.targetLanguageCode,
            originalFilename: filename,
            originalFileExtension: (filename as NSString).pathExtension.lowercased(),
            originalMimeType: sourceFormat == .markdown ? "text/markdown" : "text/plain",
            originalUTI: values.typeIdentifier ?? fallbackUTI,
            originalByteSize: decoded.byteSize ?? byteSize
        )
    }
}
