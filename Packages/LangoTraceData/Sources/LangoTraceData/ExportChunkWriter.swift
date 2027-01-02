import Foundation

struct ExportChunkWriter {
    private let byteLimit: Int
    private let chunkSize: Int
    private let write: @Sendable (Data) throws -> Void
    private var buffer = Data()
    private(set) var byteCount = 0

    init(chunkSize: Int, byteLimit: Int?, write: @escaping @Sendable (Data) throws -> Void) {
        self.byteLimit = byteLimit ?? Int.max
        self.chunkSize = chunkSize
        self.write = write
        buffer.reserveCapacity(min(chunkSize, self.byteLimit, 64 * 1024))
    }

    mutating func appendUTF8(_ value: String) throws {
        try append(Data(value.utf8))
    }

    mutating func append(_ data: Data) throws {
        guard data.count <= byteLimit - byteCount - buffer.count else {
            throw ExportStreamError.byteLimitExceeded
        }
        var offset = 0
        while offset < data.count {
            let available = chunkSize - buffer.count
            let length = min(available, data.count - offset)
            buffer.append(data.subdata(in: offset ..< offset + length))
            offset += length
            if buffer.count == chunkSize {
                try flush()
            }
        }
    }

    mutating func finish() throws {
        if !buffer.isEmpty {
            try flush()
        }
    }

    private mutating func flush() throws {
        guard !buffer.isEmpty else { return }
        try Task.checkCancellation()
        let chunk = buffer
        buffer.removeAll(keepingCapacity: true)
        try write(chunk)
        try Task.checkCancellation()
        byteCount += chunk.count
    }
}
