import Foundation

/// The feature task whose built-in Prompt Preset can currently be selected per
/// language space. The stored preset ID remains opaque to Core. LangoTraceAI
/// owns the catalog and validates that an ID is executable for this task.
public enum PromptPresetPreferenceTask: String, Codable, CaseIterable, Equatable, Sendable {
    case learningMaterialGeneration
}

public struct PromptPresetPreference: Equatable, Sendable {
    public let spaceID: String
    public let task: PromptPresetPreferenceTask
    public let promptPresetID: String
    public let updatedAt: Date

    public init(
        spaceID: String,
        task: PromptPresetPreferenceTask,
        promptPresetID: String,
        updatedAt: Date
    ) {
        self.spaceID = spaceID
        self.task = task
        self.promptPresetID = promptPresetID
        self.updatedAt = updatedAt
    }

    public static func validateSpaceID(_ spaceID: String) throws {
        guard isValidIdentifier(spaceID) else { throw PromptPresetPreferenceError.invalidInput }
    }

    private static func isValidIdentifier(_ value: String) -> Bool {
        !value.utf8.contains(0) && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func validated() throws -> PromptPresetPreference {
        try Self.validateSpaceID(spaceID)
        guard Self.isValidIdentifier(promptPresetID) else {
            throw PromptPresetPreferenceError.invalidInput
        }
        return self
    }
}

public enum PromptPresetPreferenceError: Error, Equatable, Sendable {
    case invalidInput
}

public protocol PromptPresetPreferenceRepository: Sendable {
    func load(
        spaceID: String,
        task: PromptPresetPreferenceTask
    ) async throws -> PromptPresetPreference?

    func save(_ preference: PromptPresetPreference) async throws

    func clear(
        spaceID: String,
        task: PromptPresetPreferenceTask
    ) async throws
}
