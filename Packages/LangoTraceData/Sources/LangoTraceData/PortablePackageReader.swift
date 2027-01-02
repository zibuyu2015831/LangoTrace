import Foundation
import LangoTraceCore

public enum ImportStreamError: Error, Equatable, Sendable {
    case byteLimitExceeded
}

/// One reader per selected file. No database transaction or security-scoped
/// URL is retained by the decoded package.
final class PortablePackageReader {
    private let read: @Sendable (Int) throws -> Data?
    private var remaining: Int
    private var chunk = Data()
    private var offset = 0
    private var ended = false
    private let decoder = JSONDecoder()
    private let malformed = ImportError(reason: .malformed)

    init(byteLimit: Int, read: @escaping @Sendable (Int) throws -> Data?) {
        remaining = byteLimit
        self.read = read
        decoder.dateDecodingStrategy = .secondsSince1970
    }

    private enum Field: String {
        case manifest, entries, memories, readingDocuments
    }

    private func nextField(seen: inout Set<Field>) throws -> Field? {
        guard try peek() == 34 else { throw malformed }
        let key = try single(String.self, kind: .key)
        try consume(58)
        guard let field = Field(rawValue: key) else { return nil }
        guard seen.insert(field).inserted else { throw malformed }
        return field
    }

    func decode() throws -> PortableExportPackage {
        try start()
        try consume(123)
        var keys = Set<Field>()
        var manifest: ExportManifest?
        var entries: [PortableEntrySnapshot]?
        var memories: [PortableMemorySnapshot]?
        var documents: [PortableReadingDocumentSnapshot] = []
        while try peek() != 125 {
            switch try nextField(seen: &keys) {
            case .manifest: manifest = try single(ExportManifest.self, kind: .member)
            case .entries: entries = try rows()
            case .memories: memories = try rows()
            case .readingDocuments:
                documents = try readingDocuments()
            case nil:
                _ = try single(Discard.self, kind: .member)
            }
            if try peek() == 125 { break }
            try consume(44)
        }
        try consume(125)
        guard try peek() == nil, let manifest, let entries, let memories else { throw malformed }
        return PortableExportPackage(
            manifest: manifest, entries: entries, memories: memories, readingDocuments: documents
        )
    }

    private func readingDocuments() throws -> [PortableReadingDocumentSnapshot] {
        if try peek() != 110 { return try rows() }
        guard try single(Int?.self, kind: .member) == nil else { throw malformed }
        return []
    }

    private struct Discard: Decodable {
        init(from _: Decoder) {}
    }

    private func rows<Row: Decodable>() throws -> [Row] {
        try consume(91)
        var result: [Row] = []
        while true {
            try Task.checkCancellation()
            try result.append(contentsOf: decode([Row].self, bytes: frame(.rows)))
            if try peek() == 93 {
                try consume(93)
                return result
            }
            try consume(44)
        }
    }

    private func single<Value: Decodable>(_: Value.Type, kind: PortableJSONFrame.Kind) throws -> Value {
        let values = try decode([Value].self, bytes: frame(kind))
        guard values.count == 1 else { throw malformed }
        return values[0]
    }

    private func decode<Value: Decodable>(_ type: Value.Type, bytes: Data) throws -> Value {
        try Task.checkCancellation()
        do {
            return try decoder.decode(type, from: bytes)
        } catch {
            throw malformed
        }
    }

    private func frame(_ kind: PortableJSONFrame.Kind) throws -> Data {
        var scanner = PortableJSONFrame(kind)
        // Wrapping keys and members as well as row batches keeps JSONDecoder
        // from interpreting an embedded BOM as a fresh document encoding.
        var value = Data([91])
        while try ensureInput() {
            try Task.checkCancellation()
            let start = offset
            let end = min(chunk.count, start + 65536)
            let consumed = try chunk.withUnsafeBytes { raw in
                try scanner.scan(UnsafeRawBufferPointer(rebasing: raw[start ..< end]), accumulated: value.count)
            }
            let lower = chunk.startIndex + start
            value.append(chunk[lower ..< lower + consumed])
            offset += consumed
            if offset < end {
                value.append(93)
                return value
            }
        }
        throw malformed
    }

    private func consume(_ expected: UInt8) throws {
        guard try peek() == expected else { throw malformed }
        offset += 1
    }

    private func peek() throws -> UInt8? {
        while try ensureInput() {
            let byte = chunk[chunk.startIndex + offset]
            if !PortableJSONFrame.isWhitespace(byte) { return byte }
            offset += 1
        }
        return nil
    }

    private func ensureInput() throws -> Bool {
        if offset < chunk.count { return true }
        guard let next = try fetch() else { return false }
        chunk = next
        offset = 0
        return true
    }

    private func fetch() throws -> Data? {
        guard !ended else { return nil }
        try Task.checkCancellation()
        guard remaining >= 0 else { throw ImportStreamError.byteLimitExceeded }
        let requested = min(65535, remaining) + 1
        let next = try read(requested)
        try Task.checkCancellation()
        guard let next else {
            ended = true
            return nil
        }
        guard next.count <= remaining else { throw ImportStreamError.byteLimitExceeded }
        guard !next.isEmpty, next.count <= requested else { throw malformed }
        remaining -= next.count
        return next
    }

    private func start() throws {
        // Detect byte order even when the source returns very short chunks.
        while chunk.count < 4, let next = try fetch() { chunk.append(next) }
        let prefix = Array(chunk.prefix(4))
        if prefix.starts(with: [239, 187, 191]) {
            offset = 3
        } else if prefix.contains(0) || prefix.starts(with: [255, 254]) || prefix.starts(with: [254, 255]) {
            // Older UTF-16/32 files are uncommon. Transcode them within the
            // same input limit, and use the same field checks after conversion.
            while let next = try fetch() { chunk.append(next) }
            let bom32 = prefix.starts(with: [0, 0, 254, 255]) || prefix.starts(with: [255, 254, 0, 0])
            let encoding: String.Encoding = if bom32 {
                .utf32
            } else if prefix.starts(with: [255, 254]) || prefix.starts(with: [254, 255]) {
                .utf16
            } else if prefix.starts(with: [0, 0]) {
                .utf32BigEndian
            } else if prefix.count == 4, prefix[1] == 0, prefix[2] == 0 {
                .utf32LittleEndian
            } else {
                prefix.first == 0 ? .utf16BigEndian : .utf16LittleEndian
            }
            // String(data:encoding:) silently drops an incomplete final code unit.
            let width = [String.Encoding.utf32, .utf32BigEndian, .utf32LittleEndian].contains(encoding) ? 4 : 2
            guard chunk.count.isMultiple(of: width),
                  let text = String(data: chunk, encoding: encoding) else { throw malformed }
            chunk = Data(text.utf8)
        }
    }
}
