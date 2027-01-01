import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

/// Covers the E6 preview-card + request-log presentation models. The preview
/// renders the real projection when generation is configured, keeps the local
/// draft copy for mock renderings, and shows an unavailable state when no
/// projection is available (never a fabricated "will send" promise). The log
/// row model is content-free.
@Suite("AI request preview card + log row models")
struct RequestPreviewCardTests {
    private func makeEntry() -> LearningEntry {
        LearningEntry(
            id: "e1",
            spaceID: "s1",
            title: "Coffee",
            body: "今天我去了咖啡馆。",
            source: .typedText,
            scene: "生活",
            createdAt: Date(timeIntervalSince1970: 1_800_000_000)
        )
    }

    private func makeRendering(isMock: Bool) -> LearningRendering {
        LearningRendering(
            id: "m1",
            entryID: "e1",
            targetText: "Learning text",
            promptLabel: "prompt",
            providerLabel: "gpt-4o",
            isMock: isMock,
            sourceEntryBodyHash: "hash",
            sentences: []
        )
    }

    private func projection() -> AIRequestPreviewProjection {
        AIRequestPreviewProjection(
            capability: .learningMaterialGeneration,
            providerPresetID: "openai",
            modelName: "gpt-4.1-mini",
            promptID: "builtin.learning_material",
            promptVersion: "1",
            lengthBucket: .medium,
            includedContent: [.currentEntryBody],
            excludedContent: [
                .historicalEntries, .photoAttachments, .audioRecordings,
                .longTermMemory, .apiCredential, .otherLanguageSpaces,
            ]
        )
    }

    @Test("a real projection renders provider, model and included content categories")
    func realProjectionRendersFields() {
        let model = RequestPreviewCardModel(
            projection: projection(), entry: makeEntry(), rendering: makeRendering(isMock: false)
        )
        guard case let .projected(provider, modelName, _, includedLabels) = model.state else {
            Issue.record("expected projected state")
            return
        }
        #expect(provider == "openai")
        #expect(modelName == "gpt-4.1-mini")
        #expect(includedLabels == [localizedString("requestPreview.content.currentEntryBody")])
    }

    @Test("curatedLearnerStyle descriptor renders its localized included label (LM03-S4a)")
    func curatedLearnerStyleHasIncludedLabel() {
        let label = RequestPreviewCardModel.label(for: .curatedLearnerStyle)
        #expect(label == localizedString("requestPreview.content.curatedLearnerStyle"))
        #expect(!label.isEmpty)
    }

    @Test("a mock rendering keeps the local draft copy")
    func mockRenderingKeepsLocalDraft() {
        let model = RequestPreviewCardModel(
            projection: projection(), entry: makeEntry(), rendering: makeRendering(isMock: true)
        )
        guard case .localDraft = model.state else {
            Issue.record("expected local draft state")
            return
        }
    }

    @Test("Missing configuration cannot establish whether generation is offline")
    func noProjectionShowsUnavailable() {
        let model = RequestPreviewCardModel(
            projection: nil, entry: makeEntry(), rendering: makeRendering(isMock: false)
        )
        #expect(model.state == .unavailable)
    }

    @MainActor
    @Test("Request logs distinguish an unavailable store, failed read, empty log and successful retry")
    func logStateAndRetry() async {
        let model = AIRequestLogListModel()
        #expect(model.state == .loading)
        await model.load(.disabled)
        #expect(model.state == .failed)
        await model.load(AIRequestLogActions { [] })
        #expect(model.state == .loaded([]))
        await model.load(AIRequestLogActions { throw CocoaError(.fileReadUnknown) })
        #expect(model.state == .failed)
        let entry = logEntry(status: .success, failureBucket: nil)
        await model.load(AIRequestLogActions { [entry] })
        #expect(model.state == .loaded([AIRequestLogRowModel(entry: entry)]))
    }

    @MainActor
    @Test("Cancelled log reads cannot publish a stale empty result")
    func cancelledLogRead() async {
        let model = AIRequestLogListModel()
        let task = Task {
            await model.load(AIRequestLogActions {
                withUnsafeCurrentTask { $0?.cancel() }
                return []
            })
        }
        await task.value
        #expect(model.state == .loading)
        await model.load(.disabled)
        #expect(model.state == .failed)
    }

    @Test("a failed log row carries a failure label, a successful one does not")
    func logRowFailureLabel() {
        let failed = AIRequestLogRowModel(entry: logEntry(status: .failed, failureBucket: .network))
        let success = AIRequestLogRowModel(entry: logEntry(status: .success, failureBucket: nil))
        #expect(failed.failureLabel == localizedString("aiRequestLog.failure.network"))
        #expect(failed.statusLabel == localizedString("aiRequestLog.status.failed"))
        #expect(success.failureLabel == nil)
    }

    @Test("log row capability label maps to user-facing copy")
    func logRowCapabilityLabel() {
        let row = AIRequestLogRowModel(entry: logEntry(status: .success, failureBucket: nil))
        #expect(row.capabilityLabel == localizedString("aiRequestLog.capability.learningMaterialGeneration"))
    }

    private func logEntry(status: AIRequestLogStatus, failureBucket: AIRequestLogFailureBucket?) -> AIRequestLogEntry {
        AIRequestLogEntry(
            id: "log-1",
            operationID: DiagnosticOperationID(rawValue: "op-1"),
            capability: .learningMaterialGeneration,
            providerPresetID: "openai",
            endpointPurpose: .textGeneration,
            adapterKind: .openAICompatibleChat,
            modelName: "gpt",
            promptID: "p",
            promptVersion: "1",
            inputLengthBucket: .short,
            status: status,
            failureBucket: failureBucket,
            createdAt: Date(timeIntervalSince1970: 0)
        )
    }
}

extension RequestPreviewCardTests {
    @Test("Every request preview label has all interface languages and preserves its two format arguments")
    func completeRequestPreviewCopy() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        let keys = strings.keys.filter { $0.hasPrefix("requestPreview.") }
        #expect(keys.contains("requestPreview.content.currentEntryBody"))
        #expect(keys.contains("requestPreview.unavailable"))
        for key in keys {
            let localized = try #require(strings[key]?["localizations"] as? [String: [String: Any]])
            let expected = ["requestPreview.external.body", "requestPreview.localMock.body"].contains(key) ? 2 : 0
            let invalid = InterfaceLanguagePreference.supportedLanguageCodes.filter { code in
                let unit = localized[code]?["stringUnit"] as? [String: String]
                guard let value = unit?["value"], !value.isEmpty else { return true }
                return value.components(separatedBy: "%@").count != expected + 1 ||
                    value.replacingOccurrences(of: "%@", with: "").contains("%")
            }
            #expect(invalid.isEmpty, "Missing or invalid preview text for \(key)")
        }
    }
}

extension RequestPreviewCardTests {
    @Test("An outgoing projection follows its window without showing a local-only badge")
    func previewLocale() {
        let locale = Locale(identifier: "de")
        let card = RequestPreviewCardModel(projection: projection(), entry: makeEntry(), rendering: nil, locale: locale)
        #expect(!card.showsLocalDraft)
        #expect(card.state == .projected(
            provider: "openai", model: "gpt-4.1-mini", lengthLabel: "Mittel", includedLabels: ["Aktueller Eintragstext"]
        ))
        let unavailable = RequestPreviewCardModel(projection: nil, entry: makeEntry(), rendering: nil, locale: locale)
        #expect(!unavailable.showsLocalDraft)
        #expect(unavailable.state == .unavailable)
        let draft = RequestPreviewCardModel(
            projection: nil, entry: makeEntry(), rendering: makeRendering(isMock: true), locale: locale
        )
        #expect(draft.showsLocalDraft)
        guard case let .localDraft(text) = draft.state else {
            Issue.record("Expected draft")
            return
        }
        #expect(text.contains("Coffee"))
        #expect(text.contains("prompt"))
        #expect(text.contains("Bestätigung"))
    }
}

extension RequestPreviewCardTests {
    @Test("Preview descriptors by language", arguments: InterfaceLanguagePreference.supportedLanguageCodes)
    func descriptorCoverage(_ language: String) {
        let locale = Locale(identifier: language)
        let excluded: Set<AIRequestContentDescriptor> = [
            .historicalEntries, .photoAttachments, .audioRecordings,
            .longTermMemory, .apiCredential, .otherLanguageSpaces,
        ]
        for descriptor in AIRequestContentDescriptor.allCases {
            let label = RequestPreviewCardModel.label(for: descriptor, locale: locale)
            #expect(label.isEmpty == excluded.contains(descriptor))
            #expect(!label.hasPrefix("requestPreview."))
        }
        var value = projection()
        value.includedContent += [.apiCredential, .audioRecordings, .otherLanguageSpaces]
        let card = RequestPreviewCardModel(projection: value, entry: makeEntry(), rendering: nil, locale: locale)
        #expect(card.state == .unavailable)
    }

    @Test("A material analysis preview names the learning text instead of the entry")
    func analysisSource() {
        var value = projection()
        value.includedContent = [.currentLearningText]
        let card = RequestPreviewCardModel(projection: value, entry: makeEntry(), rendering: nil)
        guard case let .projected(_, _, _, labels) = card.state else {
            Issue.record("Expected analysis preview")
            return
        }
        #expect(labels == [localizedString("requestPreview.content.currentLearningText")])
    }

    @Test("Contradictory, incomplete and unrelated projections cannot promise a disclosure")
    func incompleteProjection() {
        let changes: [(inout AIRequestPreviewProjection) -> Void] = [
            { $0.providerPresetID = " " }, { $0.modelName = nil }, { $0.includedContent = [] },
            { $0.includedContent = [.currentEntryBody, .currentEntryBody] },
            { $0.excludedContent.append(.currentEntryBody) },
            { $0.excludedContent.removeAll { $0 == .apiCredential } },
            { $0.excludedContent.append(.photoAttachments) },
            { $0.capability = .companionConversation },
        ]
        for change in changes {
            var value = projection()
            change(&value)
            let card = RequestPreviewCardModel(projection: value, entry: makeEntry(), rendering: nil)
            #expect(card.state == .unavailable)
            #expect(!card.showsLocalDraft)
        }
    }
}
