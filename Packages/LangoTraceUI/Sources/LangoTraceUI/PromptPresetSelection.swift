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

struct LearningMaterialPromptPresetSelector: View {
    let options: [LearningMaterialPromptPresetOption]
    let selectedID: String?
    let selectionState: PromptPresetSelectionState
    let onSelect: (String?) -> Void

    private var selectedOption: LearningMaterialPromptPresetOption? {
        guard let selectedID else { return options.first }
        return options.first(where: { $0.id == selectedID })
    }

    private var errorKey: String? {
        if selectionState == .failed { return "promptPreset.learningMaterial.saveFailed" }
        if selectionState == .loadFailed || selectedOption == nil { return "promptPreset.learningMaterial.loadFailed" }
        return nil
    }

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button {
                    onSelect(option.id)
                } label: {
                    HStack {
                        localizedText(option.titleKey)
                        if option.id == selectedOption?.id { Image(systemName: "checkmark") }
                    }
                }
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(LangoTraceDesign.ColorToken.accent)
                VStack(alignment: .leading, spacing: 3) {
                    localizedText("promptPreset.learningMaterial.label")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                    if let selectedOption {
                        localizedText(selectedOption.titleKey)
                            .font(.body.weight(.medium))
                        localizedText(selectedOption.summaryKey)
                            .font(.footnote)
                            .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                    }
                    if let errorKey {
                        localizedText(errorKey)
                            .font(.caption)
                            .foregroundStyle(LangoTraceDesign.ColorToken.stateError)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LangoTraceDesign.ColorToken.elevatedPaper)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(selectionState == .loading || selectionState == .saving)
        .accessibilityLabel(localizedText("promptPreset.learningMaterial.accessibilityLabel"))
        .accessibilityValue(localizedText(selectedOption?.titleKey ?? "promptPreset.learningMaterial.loadFailed"))
        .accessibilityHint(errorKey.map { localizedText($0) } ?? Text(""))
    }
}
