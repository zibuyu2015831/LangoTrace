import Foundation
import LangoTraceCore
import SwiftUI

public struct PortableTransferActions: Sendable {
    public typealias Export = @Sendable (String, @escaping @Sendable (Data) throws -> Void) async throws -> Void
    public let export: Export
    public let preview: @Sendable (Data, String) async throws -> ImportPreview
    public let merge: @Sendable (Data, String, ImportResult) async throws -> ImportResult

    public init(
        export: @escaping Export,
        preview: @escaping @Sendable (Data, String) async throws -> ImportPreview,
        merge: @escaping @Sendable (Data, String, ImportResult) async throws -> ImportResult
    ) {
        self.export = export
        self.preview = preview
        self.merge = merge
    }
}

public extension EnvironmentValues {
    @Entry var portableTransferActions: PortableTransferActions?
}
