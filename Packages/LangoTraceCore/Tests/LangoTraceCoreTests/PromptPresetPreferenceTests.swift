import Foundation
import LangoTraceCore
import Testing

@Suite("Prompt Preset preferences")
struct PromptPresetPreferenceTests {
    @Test("generation preference carries an opaque preset id and timestamp")
    func generationPreferenceCarriesOpaquePresetID() throws {
        let preference = PromptPresetPreference(
            spaceID: "space-1",
            task: .learningMaterialGeneration,
            promptPresetID: "builtin.learning_material.generate.v1",
            updatedAt: Date(timeIntervalSince1970: 100)
        )

        #expect(try preference.validated() == preference)
        #expect(preference.task.rawValue == "learningMaterialGeneration")
    }

    @Test("preference validation rejects blank identifiers")
    func preferenceValidationRejectsBlankIdentifiers() {
        let cases = [
            PromptPresetPreference(
                spaceID: "",
                task: .learningMaterialGeneration,
                promptPresetID: "preset",
                updatedAt: Date()
            ),
            PromptPresetPreference(
                spaceID: "space-1",
                task: .learningMaterialGeneration,
                promptPresetID: "  ",
                updatedAt: Date()
            ),
        ]

        for preference in cases {
            #expect(throws: PromptPresetPreferenceError.invalidInput) {
                try preference.validated()
            }
        }
    }
}

extension PromptPresetPreferenceTests {
    @Test("Opaque identifiers cannot carry hidden suffixes")
    func preferenceValidationRejectsNUL() throws {
        for (space, preset) in [("space\0x", "p"), ("space", "p\0x"), ("space", "\0")] {
            let value = PromptPresetPreference(
                spaceID: space, task: .learningMaterialGeneration, promptPresetID: preset, updatedAt: Date()
            )
            #expect(throws: PromptPresetPreferenceError.invalidInput) { try value.validated() }
        }
        let opaque = PromptPresetPreference(
            spaceID: "space", task: .learningMaterialGeneration, promptPresetID: "custom\\0é", updatedAt: Date()
        )
        #expect(try opaque.validated() == opaque)
    }
}
