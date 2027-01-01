import LangoTraceCore
@testable import LangoTraceUI
import Testing

@Suite("Photo writing photo loading")
struct PhotoWritingPhotoLoadStateTests {
    @Test("failed photo loading can be retried")
    func failedLoadingCanBeRetried() {
        #expect(PhotoWritingPhotoLoadState.failed.canRetry)
        #expect(!PhotoWritingPhotoLoadState.idle.canRetry)
        #expect(!PhotoWritingPhotoLoadState.loading.canRetry)
        #expect(!PhotoWritingPhotoLoadState.loaded.canRetry)
    }

    @Test("photo loading exposes a distinct failure state")
    func statesAreDistinct() {
        #expect(PhotoWritingPhotoLoadState.idle != .loading)
        #expect(PhotoWritingPhotoLoadState.loading != .loaded)
        #expect(PhotoWritingPhotoLoadState.loaded != .failed)
    }
}
