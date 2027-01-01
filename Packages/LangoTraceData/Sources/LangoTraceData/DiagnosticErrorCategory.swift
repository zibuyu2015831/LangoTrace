import Foundation

/// Produces a low-sensitivity error category for persisted diagnostics.
/// Error instances can carry paths, SQL arguments or user content in their
/// descriptions, so only the concrete error type is retained.
enum DiagnosticErrorCategory {
    static func sanitized(_ error: Error) -> String {
        String(describing: type(of: error))
    }
}
