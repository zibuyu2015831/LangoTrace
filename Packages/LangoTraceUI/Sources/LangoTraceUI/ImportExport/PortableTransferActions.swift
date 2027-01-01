import Foundation
import LangoTraceCore
import SwiftUI

public struct PortableTransferTarget: Sendable {
    public let spaceID: String
    public let mode: PortableTransferMode

    public init(spaceID: String, mode: PortableTransferMode) {
        self.spaceID = spaceID
        self.mode = mode
    }
}

public struct PortableTransferActions: Sendable {
    public typealias Export = @Sendable (
        PortableTransferTarget, @escaping @Sendable (Data) throws -> Void
    ) async throws -> Void
    public let export: Export
    public let preview: @Sendable (Data, PortableTransferTarget) async throws -> ImportPreview
    public let merge: @Sendable (Data, PortableTransferTarget, ImportResult) async throws -> ImportResult

    public init(
        export: @escaping Export,
        preview: @escaping @Sendable (Data, PortableTransferTarget) async throws -> ImportPreview,
        merge: @escaping @Sendable (Data, PortableTransferTarget, ImportResult) async throws -> ImportResult
    ) {
        self.export = export
        self.preview = preview
        self.merge = merge
    }
}

public extension EnvironmentValues {
    @Entry var portableTransferActions: PortableTransferActions?
}
