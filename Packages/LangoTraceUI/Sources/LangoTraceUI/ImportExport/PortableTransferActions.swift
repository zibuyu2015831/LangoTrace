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

/// The confirmation belongs to this preview. Its file, destination and mode
/// cannot be supplied again by a view or swapped while the panel is open.
public struct PortableTransferPlan: Sendable {
    public let preview: ImportPreview
    public let confirm: @Sendable () async throws -> ImportResult

    public init(preview: ImportPreview, confirm: @escaping @Sendable () async throws -> ImportResult) {
        self.preview = preview
        self.confirm = confirm
    }
}

public struct PortableTransferActions: Sendable {
    public typealias Export = @Sendable (
        PortableTransferTarget, @escaping @Sendable (Data) throws -> Void
    ) async throws -> Void
    public let export: Export
    public let prepare: @Sendable (Data, PortableTransferTarget) async throws -> PortableTransferPlan

    public init(
        export: @escaping Export,
        prepare: @escaping @Sendable (Data, PortableTransferTarget) async throws -> PortableTransferPlan
    ) {
        self.export = export
        self.prepare = prepare
    }
}

public extension EnvironmentValues {
    @Entry var portableTransferActions: PortableTransferActions?
}
