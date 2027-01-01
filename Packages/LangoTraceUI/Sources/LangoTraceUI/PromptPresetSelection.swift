import LangoTraceCore
import SwiftUI

public struct LearningMaterialPromptPresetOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let titleKey: String
    public let summaryKey: String

    public init(id: String, titleKey: String, summaryKey: String) {
        self.id = id
        self.titleKey = titleKey
        self.summaryKey = summaryKey
    }
}

public extension EnvironmentValues {
    @Entry var learningMaterialPromptPresetOptions: [LearningMaterialPromptPresetOption] = []
    @Entry var promptPresetPreferenceRepository: (any PromptPresetPreferenceRepository)?
}
