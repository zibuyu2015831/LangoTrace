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
    @Environment(\.locale) private var locale
    @Environment(\.companionChatActions) private var actions
    @StateObject private var store: CompanionChatStore
    @State private var pendingDeletion: CompanionChatStore.DeletionConfirmation?
    @State private var preview: CompanionConsentPreview?
    @State private var loadAttempt = 0
    @State private var resolvingConsent = true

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
                    Task { await store.browseCandidates() }
                } label: {
                    Label(localizedString("companion.saved.open"), systemImage: "text.book.closed")
                }
                .disabled(resolvingConsent || preview != nil || !store.canBrowseCandidates)
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    guard let end = store.messages.last?.id else { return }
                    Task { await store.extractCandidates(through: end) }
                } label: {
                    Text(String(
                        format: localizedString(CompanionChatCopy.extractActionKey),
                        min(store.messages.count, CompanionMessagePage.size)
                    ))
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
                .disabled(!store.canChangePreferences)
            }
            ToolbarItem(placement: .secondaryAction) {
                Toggle(isOn: Binding(
                    get: { store.gentleRecastEnabled },
                    set: { enabled in Task { await store.setGentleRecast(enabled) } }
                )) {
                    localizedText(CompanionChatCopy.gentleRecastToggleKey)
                }
                .disabled(!store.canChangePreferences)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) {
                    pendingDeletion = store.confirmation(for: .clear)
                } label: {
                    localizedText(CompanionChatCopy.clearKey)
                }
                .disabled(store.confirmation(for: .clear) == nil)
            }
        }
        .sheet(item: $preview) { item in
            consentSheet(item)
        }
        .sheet(isPresented: Binding(
            get: { store.candidatePanel != nil },
            set: { if !$0 { store.dismissCandidates() } }
        )) {
            savedExpressions
        }
        .confirmationDialog(
            localizedString(pendingDeletion?.target.actionKey ?? CompanionChatCopy.clearKey),
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { request in
            Button(localizedString(request.target.actionKey), role: .destructive) {
                Task { await store.confirmDeletion(request) }
            }
        } message: { _ in
            localizedText("companion.deletion.consequence")
        }
        .task(id: loadAttempt) {
            resolvingConsent = true
            store.reconnect(actions)
            await store.load()
            let item = await store.consentPreview()
            guard !Task.isCancelled else { return }
            preview = item
            resolvingConsent = false
        }
    }

    private func consentSheet(_ item: CompanionConsentPreview) -> some View {
        let model = item.model(in: locale)
        let memory = item.kind == .memory
        let title = memory ? CompanionChatCopy.memoryPreviewTitleKey : CompanionChatCopy.topicPreviewTitleKey
        let decline = memory ? CompanionChatCopy.memoryDeclineKey : CompanionChatCopy.topicDeclineKey
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LocalizedText(title)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("\(model.provider) · \(model.model)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                disclosureSection(CompanionChatCopy.memoryPreviewSendsKey, labels: model.includedLabels)
                disclosureSection("companion.preview.base", labels: model.contextLabels)
                disclosureSection(CompanionChatCopy.memoryPreviewNotSendsKey, labels: model.excludedLabels)
                LocalizedText("companion.preview.scope")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Divider()
                Button(localizedString(CompanionChatCopy.memoryUseKey, locale: locale)) {
                    store.decide(item, enabled: true)
                    preview = nil
                }
                .buttonStyle(.borderedProminent)
                Button(localizedString(decline, locale: locale), role: .cancel) {
                    store.decide(item, enabled: false)
                    preview = nil
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .frame(minWidth: 280, minHeight: 260)
    }

    private func disclosureSection(_ key: String, labels: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LocalizedText(key)
                .font(.subheadline.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            ForEach(labels, id: \.self) { label in
                Text("• \(label)").font(.callout)
            }
        }
    }
}

extension CompanionConversation {
    private var showsStreamingReply: Bool {
        store.isSending && !store.inFlightReply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
                        .contextMenu {
                            Button {
                                Task { await store.extractCandidates(through: message.id) }
                            } label: {
                                Text(String(
                                    format: localizedString("companion.extraction.through"), CompanionMessagePage.size
                                ))
                            }
                            .disabled(!store.canExtract)
                            Button(role: .destructive) {
                                pendingDeletion = store.confirmation(for: .from(message.id))
                            } label: {
                                Label(localizedString("companion.action.deleteFrom"), systemImage: "trash")
                            }
                            .disabled(store.phase != .ready || store.isMutating)
                        }
                        .accessibilityAction(named: Text(localizedString("companion.action.deleteFrom"))) {
                            pendingDeletion = store.confirmation(for: .from(message.id))
                        }
                }
                // Transient streaming bubble (LM03-S3a): grows as deltas arrive, then
                // is replaced by the persisted assistant message on completion. Skip
                // whitespace-only partials so an empty bubble never flashes.
                if showsStreamingReply {
                    bubble(text: store.inFlightReply, isUser: false)
                }
                if let failure = store.loadFailure {
                    Text(localizedString(CompanionChatCopy.loadFailureMessageKey(failure)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                    Button(localizedString(CompanionChatCopy.retryKey)) {
                        loadAttempt += 1
                    }
                }
                if let failure = store.failure {
                    Text(localizedString(CompanionChatCopy.failureKey(failure)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                if let notice = store.changeNotice {
                    localizedText(notice.key)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let failure = store.mutationFailure, store.candidatePanel == nil {
                    VStack(spacing: 8) {
                        Text(localizedString(CompanionChatCopy.mutationFailureMessageKey(failure)))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let retry = store.retryDeletion {
                            Button(localizedString(retry.target.actionKey), role: .destructive) {
                                pendingDeletion = retry
                            }
                        }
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
                Text(String(format: localizedString(CompanionChatCopy.extractSuccessCountKey), count))
                    .font(.footnote.weight(.semibold))
            }
            if !store.candidates.isEmpty {
                candidateList
            }
        }
    }

    private var savedExpressions: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    switch store.candidatePanel {
                    case .loading:
                        ProgressView(localizedString("companion.saved.loading"))
                            .frame(maxWidth: .infinity)
                    case .failed:
                        localizedText("companion.saved.failed")
                        Button(localizedString("learningContent.retry")) {
                            Task { await store.browseCandidates() }
                        }
                        .buttonStyle(.bordered)
                    case .ready:
                        if store.candidates.isEmpty {
                            localizedText("companion.saved.empty").foregroundStyle(.secondary)
                        } else {
                            if store.mutationFailure != nil {
                                localizedText("companion.saved.depositFailed")
                                    .foregroundStyle(.secondary)
                            }
                            candidateList
                        }
                    case nil:
                        EmptyView()
                    }
                }
                .padding()
            }
            .navigationTitle(localizedString("companion.extraction.allCandidates"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizedString("common.close")) { store.dismissCandidates() }
                        .disabled(store.isDepositing)
                }
            }
        }
        .frame(minWidth: 280, minHeight: 300)
        .interactiveDismissDisabled(store.isDepositing)
    }

    @ViewBuilder private var candidateList: some View {
        if store.candidatePanel == nil {
            localizedText("companion.extraction.allCandidates")
                .font(.footnote.weight(.semibold))
        }
        Button {
            guard let request = store.depositRequest() else { return }
            Task { await store.depositAllCandidates(request) }
        } label: {
            if store.isDepositing {
                ProgressView().accessibilityLabel(localizedString(CompanionChatCopy.depositAllKey))
            } else {
                localizedText(CompanionChatCopy.depositAllKey)
            }
        }
        .buttonStyle(.bordered)
        .disabled(!store.canDeposit)
        ForEach(store.candidates) { candidate in
            candidateRow(candidate)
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
