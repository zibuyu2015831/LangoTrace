import Foundation
import LangoTraceAI
import LangoTraceCore
import Testing

struct GenerationStyleTests {
    private static let styles = [
        "builtin.learning_material.generate.v1",
        "builtin.learning_material.generate_simple.v1",
        "builtin.learning_material.generate_spoken.v1",
        "builtin.learning_material.generate_formal.v1",
    ]

    @Test("All four generation styles keep the same disclosure and structured output contract")
    func styles() throws {
        let entries = PromptPresetCatalog.builtIns(for: .learningMaterialGeneration)
        #expect(entries.map(\.id) == Self.styles)
        let input = sampleGenerationInput(sourceText: "I started work at 8.")
        let base = LearningMaterialPromptRegistry.generatePrompt(input: input, lengthBucket: .short)
        for entry in entries {
            #expect(entry.requiresRequestPreview && !entry.allowsAttachmentSummary && !entry.allowsLearnerMemory)
            #expect(entry.schemaVersion == "learning_material.v1")
            let prompt = try PromptPresetRuntime.generationPrompt(id: entry.id, input: input, lengthBucket: .short)
            #expect(prompt.id == entry.id)
            #expect(prompt.version == "1")
            #expect(prompt.user == base.user)
            #expect(prompt.system.contains("at least one useful grammar_note"))
            #expect(!prompt.system.contains(input.sourceText))
        }
    }

    @Test("The HTTP body and saved metadata reflect the confirmed register", arguments: [2, 3])
    func actualRequest(index: Int) async throws {
        let id = Self.styles[index]
        let client = try CapturingLearningMaterialHTTPClient(responses: [
            .success(.init(statusCode: 200, body: chatResponse(generationJSON(inputKind: "nativeRecord")))),
        ])
        var input = sampleGenerationInput(sourceText: "今天我去咖啡馆。")
        input.promptPresetID = id
        let result = try await LearningMaterialGenerationService(httpClient: client).generate(
            LearningMaterialServiceGenerationRequest(
                endpoint: endpoint(adapterKind: .openAICompatibleChat),
                plaintextSecret: "fake-key", input: input,
                operationID: DiagnosticOperationID(rawValue: "test-style"), lengthBucket: .short
            )
        )
        let requests = await client.requests
        #expect(requests.count == 1)
        let request = try #require(requests.first)
        let body = try #require(request.httpBody)
        let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try #require(object["messages"] as? [[String: String]])
        let system = try #require(messages.first { $0["role"] == "system" }?["content"])
        #expect(system.contains(index == 2 ? "everyday speech" : "formal written language"))
        #expect(system.contains("Preserve the speaker's meaning"))
        #expect(!system.contains(input.sourceText))
        #expect(request.jsonBodyValue("response_format.json_schema.name") == "learning_material_generation")
        #expect(result.metadata.promptID == id)
        #expect(result.metadata.promptVersion == "1")
        #expect(result.learningText == "I went to a cafe today.")
    }
}

extension GenerationStyleTests {
    @Test("Registered prompts match the reviewed system and complete user message", arguments: ["spoken", "formal"])
    func reviewedText(style: String) throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let document = root.appendingPathComponent("docs/prompts/learning-material/\(style)-learning-material.md")
        let text = try String(contentsOf: document, encoding: .utf8)
        let blocks = text.components(separatedBy: "```text\n").dropFirst().map {
            $0.components(separatedBy: "\n```")[0]
        }
        let input = sampleGenerationInput(sourceText: "我可能明天下午提交报告。")
        let prompt = try PromptPresetRuntime.generationPrompt(
            id: "builtin.learning_material.generate_\(style).v1", input: input, lengthBucket: .short
        )
        #expect(blocks.first == prompt.system)
        #expect(blocks.last == prompt.user)
    }

    @Test("Analysis and unregistered identifiers cannot select a generation style", arguments: [
        "builtin.learning_material.analyze_current_text.v1",
        "builtin.learning_material.generate_formal.v1\0extra",
        "builtin.learning_material.generate_spoken.v1 ",
    ])
    func invalidGenerationID(id: String) {
        #expect(throws: PromptPresetRuntimeError.invalidSelection) {
            try PromptPresetRuntime.generationPrompt(
                id: id, input: sampleGenerationInput(sourceText: "Example"), lengthBucket: .short
            )
        }
    }
}
