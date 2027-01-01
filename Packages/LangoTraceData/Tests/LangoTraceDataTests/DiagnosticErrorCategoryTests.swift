import Foundation
@testable import LangoTraceData
import Testing

@Suite("Diagnostic error category")
struct DiagnosticErrorCategoryTests {
    @Test("sanitizing an error keeps its type but drops its description")
    func sanitizingErrorKeepsTypeButDropsDescription() {
        let error = SensitiveError()

        let category = DiagnosticErrorCategory.sanitized(error)

        #expect(category == "SensitiveError")
        #expect(!category.contains(SensitiveError.sentinel))
    }

    private struct SensitiveError: Error, CustomStringConvertible {
        static let sentinel = "private user text / secret path"

        var description: String { Self.sentinel }
    }
}
