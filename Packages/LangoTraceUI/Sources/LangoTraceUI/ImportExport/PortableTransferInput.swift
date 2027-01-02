#if os(macOS) || os(iOS)
    import Foundation
    import Synchronization

    public extension PortableTransferActions {
        func prepareSelection(_ urls: [URL], target: PortableTransferTarget) async throws -> PortableTransferPlan {
            try await PortableTransferFile.withSelection(urls) { read in
                try await prepare(read, target)
            }
        }
    }

    extension PortableTransferFile {
        /// A preview owns its verified snapshots. Even an escaped callback must
        /// lose access to the file when preparation returns or throws.
        static func withSelection<Result: Sendable>(
            _ urls: [URL], limit: Int = byteLimit,
            perform: @Sendable (@escaping PortableTransferActions.Read) async throws -> Result
        ) async throws -> Result {
            try Task.checkCancellation()
            guard urls.count == 1, let url = urls.first, url.isFileURL else { throw PortableTransferFailure.read }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let metadata = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard metadata?.isRegularFile == true else { throw PortableTransferFailure.read }
            guard (metadata?.fileSize ?? 0) <= limit else { throw PortableTransferFailure.tooLarge }
            guard let handle = try? FileHandle(forReadingFrom: url) else { throw PortableTransferFailure.read }
            let budget = Mutex<Int?>(min(limit, byteLimit))
            defer {
                budget.withLock { $0 = nil }
                try? handle.close()
            }
            try Task.checkCancellation()
            let result = try await perform { requested in
                try budget.withLock { remaining in
                    try Task.checkCancellation()
                    guard let left = remaining, requested > 0 else { throw PortableTransferFailure.read }
                    let size = min(requested, 64 * 1024, left + 1)
                    let chunk: Data?
                    do {
                        chunk = try autoreleasepool { try handle.read(upToCount: size) }
                    } catch {
                        throw PortableTransferFailure.read
                    }
                    try Task.checkCancellation()
                    guard let chunk, !chunk.isEmpty else { return nil }
                    guard chunk.count <= left else { throw PortableTransferFailure.tooLarge }
                    remaining = left - chunk.count
                    return chunk
                }
            }
            try Task.checkCancellation()
            return result
        }
    }
#endif
