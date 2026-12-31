import LangoTraceCore
@testable import LangoTraceUI
import Testing

@Suite("Photo writing photo loading")
struct PhotoWritingPhotoLoadStateTests {
    @Test("photo loading exposes a distinct failure state")
    func statesAreDistinct() {
        #expect(PhotoWritingPhotoLoadState.idle != .loading)
        #expect(PhotoWritingPhotoLoadState.loading != .loaded)
        #expect(PhotoWritingPhotoLoadState.loaded != .failed)
    }
}
