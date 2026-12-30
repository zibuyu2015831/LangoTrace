import SwiftUI

public struct PhotoDisplayRequest: Equatable, Sendable {
    public let entryID: String
    public let maxPixelSize: Int

    public init(entryID: String, maxPixelSize: Int) {
        self.entryID = entryID
        self.maxPixelSize = max(1, maxPixelSize)
    }
}

public struct PhotoDisplayActions: Sendable {
    public var loadPhotoData: @Sendable (_ request: PhotoDisplayRequest) async -> Data?

    public init(loadPhotoData: @escaping @Sendable (PhotoDisplayRequest) async -> Data?) {
        self.loadPhotoData = loadPhotoData
    }

    public static let disabled = PhotoDisplayActions(loadPhotoData: { _ in nil })
}

public extension EnvironmentValues {
    @Entry var photoDisplayActions = PhotoDisplayActions.disabled
}
