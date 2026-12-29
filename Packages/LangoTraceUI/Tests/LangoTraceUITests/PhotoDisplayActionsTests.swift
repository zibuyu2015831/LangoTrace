@testable import LangoTraceUI
import Testing
import Foundation

@Suite("Photo display actions")
struct PhotoDisplayActionsTests {
    @Test("display request clamps invalid pixel bounds")
    func displayRequestClampsInvalidPixelBounds() {
        let request = PhotoDisplayRequest(entryID: "entry-1", maxPixelSize: 0)

        #expect(request.entryID == "entry-1")
        #expect(request.maxPixelSize == 1)
    }

    @Test("display action receives the requested pixel bound")
    func displayActionReceivesRequestedPixelBound() async {
        let recorder = RequestRecorder()
        let actions = PhotoDisplayActions { request in
            await recorder.record(request)
            return nil
        }
        let request = PhotoDisplayRequest(entryID: "entry-1", maxPixelSize: 256)

        _ = await actions.loadPhotoData(request)

        #expect(await recorder.lastRequest() == request)
    }

    @Test("entry card and detail request bounded display images")
    func entryViewsRequestBoundedDisplayImages() throws {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/LangoTraceUI/PhoneMainSupportingViews.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        #expect(source.contains("PhotoDisplayRequest(entryID: entry.id, maxPixelSize: 1_600)"))
        #expect(source.contains("PhotoDisplayRequest(entryID: entry.id, maxPixelSize: 256)"))
    }
}

private actor RequestRecorder {
    private var request: PhotoDisplayRequest?

    func record(_ request: PhotoDisplayRequest) {
        self.request = request
    }

    func lastRequest() -> PhotoDisplayRequest? {
        request
    }
}
