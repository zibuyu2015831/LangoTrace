import SwiftUI

/// Settings row for the Language Companion on/off switch (ADR-008 §2.6, default
/// OFF). Reads + writes the feature flag straight from the environment, so it can
/// be dropped into any of the three platforms' settings lists without threading
/// the flag through every view initializer.
struct CompanionSettingsToggleRow: View {
    @Environment(\.companionFeatureEnabled) private var isEnabled
    @Environment(\.setCompanionFeatureEnabled) private var setEnabled

    var body: some View {
        Toggle(isOn: Binding(
            get: { isEnabled },
            set: { setEnabled($0) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                localizedText(CompanionChatCopy.settingsToggleKey)
                localizedText(CompanionChatCopy.settingsToggleDescriptionKey)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct CompanionConsentPanel: View {
    @ObservedObject var settings: CompanionConsentSettings
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LocalizedText("settings.companion.privacy")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            row(settings.control(.memory))
            Divider()
            row(settings.control(.topic))
            LocalizedText("settings.companion.nextRequirement")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ item: CompanionConsentSettings.Control) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                description(item).fixedSize()
                Spacer(minLength: 0)
                action(item).fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                description(item)
                action(item)
            }
        }
    }

    private func description(_ item: CompanionConsentSettings.Control) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LocalizedText(item.titleKey)
            LocalizedText(item.statusKey)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func action(_ item: CompanionConsentSettings.Control) -> some View {
        let label = localizedString(item.actionKey, locale: locale)
        let title = localizedString(item.titleKey, locale: locale)
        return Button {
            settings.apply(item)
        } label: {
            LocalizedText(item.actionKey)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("\(label), \(title)"))
        .accessibilityValue(Text(localizedString(item.statusKey, locale: locale)))
    }
}
