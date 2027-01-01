import Foundation
import LangoTraceCore

public typealias ExplanationCacheStorage = ReadingExplanationCacheRepositoryProtocol

public enum ReadingAsyncState: Equatable, Sendable {
    case idle
    case loading
    case failed
}

public enum ReadingDocumentSaveFailure: Equatable, Sendable {
    case emptyBody
    case conflict
    case generic

    public var messageKey: String {
        switch self {
        case .emptyBody:
            "reading.editor.error.emptyBody"
        case .conflict:
            "reading.editor.error.conflict"
        case .generic:
            "reading.editor.error.generic"
        }
    }
}
