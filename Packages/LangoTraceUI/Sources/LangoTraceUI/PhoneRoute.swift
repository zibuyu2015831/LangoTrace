import LangoTraceData

enum PhoneRoute: Hashable {
    case entryDetail(String)
    case bilingualReading(String)
    case readingDocument(String)
    case practiceSentenceList(String)
    case practiceSentence(PracticeSessionRouteSeed)
    case settings(SettingsCapability.Kind)
    case settingsList
    /// Learner profile overview (LM02) — an independent settings navigation item,
    /// not a `SettingsCapability`.
    case learnerProfile
    /// Language Companion chat (LM03-S1). Reached from the practice-tab secondary
    /// entry (seed nil) or a record's "talk about this record" entry (seed with
    /// `sourceEntryID`).
    case companionChat(CompanionChatRouteSeed)
}

enum PhoneSheet: Identifiable {
    case entryEditor
    case search
    case photoWriting
    case languageSpaceSwitcher

    var id: String {
        switch self {
        case .entryEditor:
            "entry-editor"
        case .search:
            "search"
        case .photoWriting:
            "photo-writing"
        case .languageSpaceSwitcher:
            "language-space-switcher"
        }
    }
}
