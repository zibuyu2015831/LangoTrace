/// GRDB binds and reads Swift strings as zero-terminated text. Do not let a
/// successful write replace a user value with just its prefix. Never include
/// the original text in this error.
enum StorageTextError: Error, Equatable {
    case embeddedNUL
}

enum StorageText {
    static func isBindable(_ values: String?...) -> Bool {
        values.allSatisfy { $0?.utf8.contains(0) != true }
    }
}
