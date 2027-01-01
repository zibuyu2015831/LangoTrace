import LangoTraceData
import SwiftUI

enum EntrySceneFilter: Hashable {
    case all
    case untagged
    case label(String)

    static func labels(in entries: [LearningEntry], spaceID: String) -> [String] {
        var seen: Set<String> = []
        return entries.compactMap { entry in
            guard !entry.scene.isEmpty, entry.spaceID.utf8.elementsEqual(spaceID.utf8) else { return nil }
            let label = entry.scene.trimmingCharacters(in: .whitespacesAndNewlines)
            return !label.isEmpty && seen.insert(label).inserted ? label : nil
        }
    }

    func filtered(_ entries: [LearningEntry]) -> [LearningEntry] {
        guard self != .all else { return entries }
        let target: String = if case let .label(value) = self { value } else { "" }
        return entries.filter { $0.scene.trimmingCharacters(in: .whitespacesAndNewlines) == target }
    }
}

struct EntrySceneMenu: View {
    let labels: [String]
    @Binding var selection: EntrySceneFilter
    @Environment(\.locale) private var locale

    private var selectedLabel: String {
        switch selection {
        case .all: localizedString("entry.scene.all", locale: locale)
        case .untagged: localizedString("entry.scene.untagged", locale: locale)
        case let .label(text): text
        }
    }

    var body: some View {
        if !labels.isEmpty {
            Menu {
                Picker(selection: $selection) {
                    LocalizedText("entry.scene.all").tag(EntrySceneFilter.all)
                    LocalizedText("entry.scene.untagged").tag(EntrySceneFilter.untagged)
                    ForEach(labels, id: \.self) { label in
                        Text(verbatim: label).tag(EntrySceneFilter.label(label))
                    }
                } label: {
                    LocalizedText("entry.scene.title")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: selection == .all ? "tag" : "tag.fill")
                    Text(verbatim: selectedLabel).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(LangoTraceDesign.ColorToken.accent)
                .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(localizedString("entry.scene.title", locale: locale)))
            .accessibilityValue(Text(verbatim: selectedLabel))
        }
    }
}

struct EntrySceneControl: View {
    let entry: LearningEntry
    let labels: [String]
    let save: (LearningEntry, String) throws -> Void
    @State private var editing: LearningEntry?
    @Environment(\.locale) private var locale

    var body: some View {
        Button { editing = entry } label: {
            HStack(spacing: 8) {
                Image(systemName: "tag")
                if entry.scene.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    LocalizedText("entry.scene.add")
                } else {
                    Text(verbatim: entry.scene).lineLimit(2)
                    Image(systemName: "pencil").font(.caption)
                }
            }
            .font(.subheadline)
            .foregroundStyle(LangoTraceDesign.ColorToken.accent)
            .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(localizedString(
            entry.scene.isEmpty ? "entry.scene.add" : "entry.scene.title", locale: locale
        )))
        .accessibilityValue(Text(verbatim: entry.scene))
        .sheet(item: $editing) { original in
            EntrySceneEditor(original: original, labels: labels, save: save)
        }
    }
}

struct EntrySceneEditor: View {
    let original: LearningEntry
    let labels: [String]
    let save: (LearningEntry, String) throws -> Void
    @State private var draft: String
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    init(original: LearningEntry, labels: [String], save: @escaping (LearningEntry, String) throws -> Void) {
        self.original = original
        self.labels = labels
        self.save = save
        _draft = State(initialValue: original.scene)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(localizedString("entry.scene.title", locale: locale), text: $draft, axis: .vertical)
                        .lineLimit(1 ... 4)
                        .submitLabel(.done)
                        .onSubmit(commit)
                    if !draft.isEmpty {
                        Button { draft = "" } label: { LocalizedText("entry.scene.clear") }
                    }
                } footer: {
                    if let issue { LocalizedText(issue).foregroundStyle(.red) }
                }
                if !labels.isEmpty {
                    Section {
                        ForEach(labels.prefix(8), id: \.self) { label in
                            Button { draft = label } label: {
                                HStack {
                                    Text(verbatim: label)
                                    Spacer()
                                    if label == draft { Image(systemName: "checkmark") }
                                }
                                .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: { LocalizedText("entry.scene.reuse") }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(localizedString("entry.scene.title", locale: locale))
            #if os(macOS)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        Divider()
                        HStack {
                            Spacer()
                            Button { dismiss() } label: { LocalizedText("common.cancel") }
                                .keyboardShortcut(.cancelAction)
                            Button(action: commit) { LocalizedText("common.save") }
                                .keyboardShortcut(.defaultAction)
                                .disabled(draft.utf8.elementsEqual(original.scene.utf8))
                        }
                        .padding(16)
                    }
                    .background(.background)
                }
            #else
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { LocalizedText("common.cancel") }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(action: commit) { LocalizedText("common.save") }
                            .disabled(draft.utf8.elementsEqual(original.scene.utf8))
                    }
                }
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 360, idealWidth: 420, minHeight: 280, idealHeight: 420)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func commit() {
        guard !draft.utf8.elementsEqual(original.scene.utf8) else { return }
        do {
            try save(original, draft)
            dismiss()
        } catch EntrySceneEditError.conflict {
            issue = "entry.scene.conflict"
        } catch EntrySceneEditError.invalid {
            issue = "entry.scene.invalid"
        } catch {
            issue = "entry.scene.failure"
        }
    }
}
