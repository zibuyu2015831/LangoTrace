#if os(macOS)
    import Foundation
    import LangoTraceCore
    @testable import LangoTraceUI
    import Synchronization
    import Testing

    struct TransferFileInputTests {
        @Test("A scoped input cannot read after return, cancellation or an early error",
              arguments: [0, 1, 2])
        func lifetime(exit: Int) async throws {
            let file = URL(fileURLWithPath: #filePath)
            let expected = try Data(contentsOf: file).prefix(3)
            let saved = Mutex<PortableTransferActions.Read?>(nil)
            let task = Task {
                try await PortableTransferFile.withSelection([file]) { read in
                    saved.withLock { $0 = read }
                    #expect(try read(3) == expected)
                    if exit == 1 { throw PortableTransferFailure.invalid }
                    if exit == 2 {
                        withUnsafeCurrentTask { $0?.cancel() }
                        _ = try read(1)
                    }
                }
            }
            switch exit {
            case 1: await #expect(throws: PortableTransferFailure.invalid) { try await task.value }
            case 2: await #expect(throws: CancellationError.self) { try await task.value }
            default: try await task.value
            }
            let expired = try #require(saved.withLock { $0 })
            #expect(throws: PortableTransferFailure.read) { try expired(1) }
        }

        @Test("A file that grows after the metadata check still respects the byte limit")
        func growth() async throws {
            let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            let file = directory.appendingPathComponent("transfer-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: file) }
            try Data([1]).write(to: file)
            try await PortableTransferFile.withSelection([file], limit: 2) { read in
                try Data([1, 2, 3]).write(to: file)
                #expect(try read(2) == Data([1, 2]))
                #expect(throws: PortableTransferFailure.tooLarge) { try read(1) }
            }
        }
    }
#endif
