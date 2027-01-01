@testable import LangoTraceData
import Testing

@Test("Settings capabilities expose interface language without changing learning context")
func settingsCapabilitiesExposeInterfaceLanguageWithoutChangingLearningContext() {
    let repository = InMemoryLearningContentRepository.seeded(spaceID: "en")
    let capabilities = repository.settingsCapabilities(for: "en")

    let interfaceLanguage = capabilities.filter { $0.kind == .interfaceLanguage }.first

    #expect(interfaceLanguage != nil)
    #expect(interfaceLanguage?.status == .mockOnly)
    #expect(interfaceLanguage?.summary == "settings.interfaceLanguage.summary")
    #expect(interfaceLanguage?.detail == "settings.interfaceLanguage.detail")
    #expect(interfaceLanguage?.nextRequirement == "settings.interfaceLanguage.nextRequirement")
}

@Test("Settings capabilities expose global appearance without changing learning context")
func settingsCapabilitiesExposeGlobalAppearanceWithoutChangingLearningContext() {
    let repository = InMemoryLearningContentRepository.seeded(spaceID: "en")
    let capabilities = repository.settingsCapabilities(for: "en")

    let appearance = capabilities.filter { $0.kind == .appearance }.first

    #expect(appearance != nil)
    #expect(appearance?.status == .ready)
    #expect(appearance?.summary == "settings.appearance.summary")
    #expect(appearance?.detail == "settings.appearance.detail")
    #expect(appearance?.nextRequirement == "settings.appearance.nextRequirement")
    #expect(appearance?.isReadOnly == true)
    #expect(SettingsCapability.Kind.appearance.systemImage == "circle.lefthalf.filled")
}

@Test("Companion leads the settings capabilities as a ready card with a chat icon")
func settingsCapabilitiesLeadWithCompanionCard() {
    #expect(SettingsCapability.Kind.allCases.contains(.companion))
    #expect(SettingsCapability.Kind.companion.systemImage == "bubble.left.and.bubble.right")

    // The settings list surfaces companion as the first capability card, directly under
    // the learner-profile row — preserving its top placement now that it is no longer a
    // bare toggle.
    let repository = InMemoryLearningContentRepository.seeded(spaceID: "en")
    let first = repository.settingsCapabilities(for: "en").first
    #expect(first?.kind == .companion)
    #expect(first?.status == .ready)
    #expect(first?.summary == "settings.companion.summary")
}

@Test("Real settings describe local language support without enabling sync or losing file actions")
func settingsCatalogLiveStatuses() throws {
    let database = try AppDatabase.inMemory()
    let bridge = GRDBLearningContentRepositoryBridge(repository: GRDBLearningContentRepository(database: database))
    let live = bridge.settingsCapabilities(for: "unused")
    #expect(UnavailableLearningContentRepository().settingsCapabilities(for: "unused").isEmpty)
    #expect(live == LearningContentProjection.defaultSettingsCapabilities)
    #expect(live.first { $0.kind == .interfaceLanguage }?.status == .ready)
    #expect(live.filter { $0.status != .ready }.map(\.kind) == [.sync])
    #expect(live.first { $0.kind == .sync }?.status == .unavailable)
    #expect(live.filter { !$0.isReadOnly }.map(\.kind) == [.importExport])
}

@Test("Fixtures use the real setting order and copy keys but keep simulated services read-only")
func settingsCatalogFixtureBoundaries() {
    let fixture = InMemoryLearningContentRepository.seeded(spaceID: "en").settingsCapabilities(for: "en")
    let live = LearningContentProjection.defaultSettingsCapabilities
    #expect(live.map(\.kind) == SettingsCapability.Kind.allCases)
    #expect(fixture.map(\.kind) == live.map(\.kind))
    #expect(fixture.allSatisfy { $0.isReadOnly })
    #expect(fixture.filter { $0.status == .unavailable }.map(\.kind) == [.sync, .importExport])
    #expect(fixture.filter { $0.status == .mockOnly }.map(\.kind) == [
        .languageSpace, .interfaceLanguage, .aiProvider, .localData,
    ])
    for (actual, preview) in zip(live, fixture) {
        let prefix = "settings.\(actual.kind.rawValue)"
        #expect(actual.summary == "\(prefix).summary")
        #expect(actual.detail == "\(prefix).detail")
        #expect(actual.nextRequirement == "\(prefix).nextRequirement")
        #expect(actual.summary == preview.summary)
        #expect(actual.detail == preview.detail)
        #expect(actual.nextRequirement == preview.nextRequirement)
    }
}
