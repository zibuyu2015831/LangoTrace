import LangoTraceCore
import SwiftUI

/// Three-platform Language Companion chat (LM03-S1). Reached from the practice-tab
/// secondary entry (cold-start) or a record's "talk about this record" entry
/// (plan-A seed). Reads the conversation seam from the environment and drives the
/// `CompanionChatStore`: a local cold-start greeting (zero outbound), send with
/// honest failure (input preserved, no faked reply), and delete / clear.
struct CompanionChatView: View {
    let languageSpace: LanguageSpacePreview
    let seed: CompanionChatRouteSeed

    var body: some View {
        CompanionConversation(languageSpace: languageSpace, seed: seed)
            .id(Identity(spaceID: languageSpace.id, seed: seed))
    }

    private struct Identity: Hashable {
        let spaceID: String
        let seed: CompanionChatRouteSeed
    }
}

private struct CompanionConversation: View {
    @Environment(\.companionChatActions) private var actions
    @StateObject private var store: CompanionChatStore
    @State private var isPresentingClearConfirm = false
    @State private var memoryPreview: CompanionMemoryPreviewModel?
    @State private var isPresentingMemoryPreview = false
    @State private var topicPreview: CompanionMemoryPreviewModel?
    @State private var isPresentingTopicPreview = false

    init(languageSpace: LanguageSpacePreview, seed: CompanionChatRouteSeed) {
        _store = StateObject(wrappedValue: CompanionChatStore(
            spaceID: languageSpace.id,
            sourceEntryID: seed.sourceEntryID,
            actions: .disabled
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            transcript
            inputBar
        }
        .navigationTitle(localizedString(CompanionChatCopy.entryTitleKey))
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    Task { await store.extractCandidates() }
                } label: {
                    localizedText(CompanionChatCopy.extractActionKey)
                }
                .disabled(!store.canExtract)
            }
            ToolbarItem(placement: .secondaryAction) {
                Toggle(isOn: Binding(
                    get: { store.usesLearnerProfile },
                    set: { enabled in Task { await store.setUsesLearnerProfile(enabled) } }
                )) {
                    localizedText(CompanionChatCopy.memoryToggleKey)
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Toggle(isOn: Binding(
                    get: { store.gentleRecastEnabled },
                    set: { enabled in Task { await store.setGentleRecast(enabled) } }
                )) {
                    localizedText(CompanionChatCopy.gentleRecastToggleKey)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) {
                    isPresentingClearConfirm = true
                } label: {
                    localizedText(CompanionChatCopy.clearKey)
                }
                .disabled(store.phase != .ready || store.messages.isEmpty || store.isMutating)
            }
        }
        .sheet(isPresented: $isPresentingMemoryPreview) {
            memoryConsentPreview
        }
        .sheet(isPresented: $isPresentingTopicPreview) {
            topicSourcingPreview
        }
        .confirmationDialog(
            localizedString(CompanionChatCopy.clearKey),
            isPresented: $isPresentingClearConfirm,
            titleVisibility: .visible
        ) {
            Button(localizedString(CompanionChatCopy.clearKey), role: .destructive) {
                Task { await store.clear() }
            }
        }
        .task {
            store.reconnect(actions)
            await store.load()
            // One-time disclosure: surface a preview once when the user has not yet
            // decided (zero-friction afterwards — never per-send). Memory first; the
            // topic-sourcing preview surfaces on a later open once Memory is decided.
            if store.needsMemoryConsentPreview {
                memoryPreview = await store.memoryPreviewModel()
                isPresentingMemoryPreview = true
            } else if store.needsTopicSourcingPreview {
                topicPreview = await store.topicPreviewModel()
                isPresentingTopicPreview = true
            }
        }
    }

    /// The one-time topic-sourcing consent preview (LM03-S2b-2). Honestly shows
    /// that a record body may be sent to find a topic, then records the decision.
    private var topicSourcingPreview: some View {
        VStack(alignment: .leading, spacing: 16) {
            localizedText(CompanionChatCopy.topicPreviewTitleKey)
                .font(.headline)
            if let preview = topicPreview {
                localizedText(CompanionChatCopy.memoryPreviewSendsKey)
                    .font(.subheadline.weight(.semibold))
                ForEach(preview.includedLabels, id: \.self) { label in
                    Text("• \(label)").font(.footnote)
                }
                localizedText(CompanionChatCopy.memoryPreviewNotSendsKey)
                    .font(.subheadline.weight(.semibold))
                ForEach(preview.excludedLabels, id: \.self) { label in
                    Text("• \(label)").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            HStack {
                Button(localizedString(CompanionChatCopy.topicDeclineKey), role: .cancel) {
                    store.setTopicConsent(.disabled)
                    isPresentingTopicPreview = false
                }
                Spacer()
                Button(localizedString(CompanionChatCopy.memoryUseKey)) {
                    store.setTopicConsent(.enabled)
                    isPresentingTopicPreview = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }

    /// The one-time Memory-injection consent preview (LM03-S2b-1). Honestly shows
    /// the curated subset that will be sent and the full memory store that will
    /// not, then records the sticky decision.
    private var memoryConsentPreview: some View {
        VStack(alignment: .leading, spacing: 16) {
            localizedText(CompanionChatCopy.memoryPreviewTitleKey)
                .font(.headline)
            if let preview = memoryPreview {
                localizedText(CompanionChatCopy.memoryPreviewSendsKey)
                    .font(.subheadline.weight(.semibold))
                ForEach(preview.includedLabels, id: \.self) { label in
                    Text("• \(label)").font(.footnote)
                }
                localizedText(CompanionChatCopy.memoryPreviewNotSendsKey)
                    .font(.subheadline.weight(.semibold))
                ForEach(preview.excludedLabels, id: \.self) { label in
                    Text("• \(label)").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer()
            HStack {
                Button(localizedString(CompanionChatCopy.memoryDeclineKey), role: .cancel) {
                    store.setMemoryConsent(.disabled)
                    isPresentingMemoryPreview = false
                }
                Spacer()
                Button(localizedString(CompanionChatCopy.memoryUseKey)) {
                    store.setMemoryConsent(.enabled)
                    isPresentingMemoryPreview = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                earlierMessagesControl
                if store.showsColdStartGreeting {
                    bubble(text: localizedString(CompanionChatCopy.coldStartGreetingKey), isUser: false)
                }
                ForEach(store.messages) { message in
                    bubble(text: message.text, isUser: message.isUser)
                }
                // Transient streaming bubble (LM03-S3a): grows as deltas arrive, then
                // is replaced by the persisted assistant message on completion. Skip
                // whitespace-only partials so an empty bubble never flashes.
                if store.isSending,
                   !store.inFlightReply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    bubble(text: store.inFlightReply, isUser: false)
                }
                if let failure = store.loadFailure {
                    Text(localizedString(CompanionChatCopy.loadFailureMessageKey(failure)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                if let failure = store.failure {
                    Text(localizedString(CompanionChatCopy.failureKey(failure)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                if let failure = store.mutationFailure {
                    VStack(spacing: 8) {
                        Text(localizedString(CompanionChatCopy.mutationFailureMessageKey(failure)))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button(localizedString(CompanionChatCopy.retryKey)) {
                            Task { await store.retryMutation() }
                        }
                        .disabled(!store.canRetryMutation)
                    }
                    .frame(maxWidth: .infinity)
                }
                extractionResults
            }
            .padding()
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
    }

    @ViewBuilder private var earlierMessagesControl: some View {
        if store.isLoadingEarlier {
            HStack {
                ProgressView()
                LocalizedText(CompanionChatCopy.loadingEarlierKey)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
        } else if store.olderMessagesFailure != nil {
            VStack(spacing: 8) {
                LocalizedText("companion.history.failed")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await store.retryEarlierMessages() }
                } label: {
                    LocalizedText("learningContent.retry")
                        .frame(minHeight: 44)
                }
                .disabled(!store.canRetryEarlierMessages)
            }
            .frame(maxWidth: .infinity)
        } else if store.hasEarlierMessages {
            Button {
                Task { await store.loadEarlierMessages() }
            } label: {
                LocalizedText(CompanionChatCopy.loadEarlierKey)
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(!store.canLoadEarlierMessages)
        }
    }

    @ViewBuilder private var extractionResults: some View {
        if store.isExtracting {
            Text(localizedString(CompanionChatCopy.extractLoadingKey))
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if let error = store.extractionFailure {
            Text(localizedString(CompanionChatCopy.extractionFailureKey(error)))
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else if let count = store.lastExtractionCount {
            if count == 0 {
                Text(localizedString(CompanionChatCopy.extractEmptyKey))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Text(String(format: localizedString(CompanionChatCopy.extractSuccessCountKey), count))
                        .font(.footnote.weight(.semibold))
                    Spacer()
                    // Session summary (LM03-S3b-2): batch-deposit every candidate into
                    // the memory review system, closing the chat → memory loop.
                    Button {
                        Task { await store.depositAllCandidates() }
                    } label: {
                        localizedText(CompanionChatCopy.depositAllKey).font(.footnote)
                    }
                    .disabled(!store.canDeposit)
                }
                ForEach(store.candidates) { candidate in
                    candidateRow(candidate)
                }
            }
        }
    }

    private func candidateRow(_ candidate: CompanionCandidatePresentation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(candidate.text).font(.subheadline.weight(.medium))
                if store.isCandidateDeposited(candidate.id) {
                    localizedText(CompanionChatCopy.depositedBadgeKey)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            Text(candidate.explanationNative).font(.caption).foregroundStyle(.secondary)
            if candidate.isSourceMessageDeleted {
                Text(localizedString(CompanionChatCopy.extractSourceDeletedKey))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bubble(text: String, isUser: Bool) -> some View {
        HStack {
            if isUser {
                Spacer(minLength: 40)
            }
            Text(text)
                .padding(10)
                .background(
                    isUser ? LangoTraceDesign.ColorToken.accent.opacity(0.15)
                        : LangoTraceDesign.ColorToken.surfaceRaised
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            if !isUser {
                Spacer(minLength: 40)
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            TextField(
                localizedString(CompanionChatCopy.inputPlaceholderKey),
                text: $store.draftText,
                axis: .vertical
            )
            .textFieldStyle(.roundedBorder)
            .lineLimit(1 ... 4)
            .onSubmit { send() }
            Button {
                send()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
            }
            .disabled(!store.canSend)
        }
        .padding()
    }

    private func send() {
        guard store.canSend else { return }
        Task { await store.send() }
    }
}
