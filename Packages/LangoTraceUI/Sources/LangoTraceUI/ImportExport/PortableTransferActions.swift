import Foundation
import LangoTraceCore
import SwiftUI

public struct PortableTransferTarget: Sendable {
    public static let fileByteLimit = 32 * 1024 * 1024
    public let exportByteLimit: Int
    public let spaceID: String
    public let mode: PortableTransferMode

    public init(
        spaceID: String, mode: PortableTransferMode, exportByteLimit: Int = PortableTransferTarget.fileByteLimit
    ) {
        self.exportByteLimit = max(0, min(exportByteLimit, Self.fileByteLimit))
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
    public typealias Read = @Sendable (Int) throws -> Data?
    public typealias Prepare = @Sendable (@escaping Read, PortableTransferTarget) async throws -> PortableTransferPlan
    public let export: Export
    public let prepare: Prepare

    public init(
        export: @escaping Export,
        prepare: @escaping Prepare
    ) {
        self.export = export
        self.prepare = prepare
    }
}

public extension EnvironmentValues {
    @Entry var portableTransferActions: PortableTransferActions?
}
