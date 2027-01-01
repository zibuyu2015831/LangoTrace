import Foundation
@testable import LangoTraceAI
import LangoTraceCore
import Testing

struct AIProviderRequestTargetTests {
    private func profile(credential: Bool = true) throws -> AIProviderConfigurationProfile {
        let now = Date(timeIntervalSince1970: 1)
        let input = AIProviderEndpointInput(
            id: "endpoint", profileID: "default", purpose: .textGeneration, isEnabled: true,
            providerPresetID: "custom", adapterKind: .openAICompatibleChat,
            baseURL: "https://example.invalid/v1", modelName: "caf\u{E9}",
            credentialID: credential ? "key" : nil, supportsImageInput: false, imageInputEnabled: false
        )
        let metadata = AIProviderCredentialMetadata(
            id: "key", profileID: "default", providerPresetID: "custom", kind: .apiKey, label: "key",
            createdAt: now, updatedAt: now
        )
        return try AIProviderConfigurationProfile(
            id: "default", displayName: "local", isDefault: true, status: .configured,
            createdAt: now, updatedAt: now,
            endpoints: [AIProviderEndpointConfiguration(input: input, createdAt: now, updatedAt: now)],
            credentials: credential ? [metadata] : []
        )
    }

    @Test("An in-flight request cannot follow a changed endpoint or credential reference")
    func changedTarget() throws {
        let saved = try profile()
        let target = try #require(AIProviderRequestTarget(defaultProfile: saved, purpose: .textGeneration))
        #expect(target.matches(saved))
        #expect(!target.matches(nil))
        let edits: [(inout AIProviderConfigurationProfile) -> Void] = [
            { $0.id = "other" }, { $0.deletedAt = .now }, { $0.isDefault = false },
            { $0.endpoints.removeAll() }, { $0.endpoints[0].isEnabled = false },
            { $0.endpoints[0].baseURL += "/different" },
            { $0.endpoints[0].modelName = "cafe\u{301}" },
            { $0.endpoints[0].profileID = "another" },
            { $0.endpoints[0].credentialID = nil },
            { $0.credentials.removeAll() }, { $0.credentials[0].profileID = "another" },
            { $0.credentials[0].keychainService = "changed" },
            { $0.credentials[0].deletedAt = .now },
            { $0.credentials[0].cleanupState = .pendingKeychainDelete },
            { $0.credentials[0].updatedAt = .now },
        ]
        for edit in edits {
            var current = saved
            edit(&current)
            #expect(!target.matches(current))
        }
    }

    @Test("Ambiguous and retired configurations cannot start a request")
    func invalidInitialTarget() throws {
        let initial = try profile()
        let edits: [(inout AIProviderConfigurationProfile) -> Void] = [
            { $0.endpoints = initial.endpoints + initial.endpoints },
            { $0.credentials = initial.credentials + initial.credentials },
            { $0.credentials[0].cleanupState = .cleanupFailed },
            { $0.credentials[0].deletedAt = .now },
            { $0.credentials[0].profileID = "other" },
            { $0.endpoints[0].isEnabled = false },
        ]
        for edit in edits {
            var saved = initial
            edit(&saved)
            #expect(AIProviderRequestTarget(defaultProfile: saved, purpose: .textGeneration) == nil)
        }
    }

    @Test("A local endpoint needs no secret, and validation and display metadata do not reroute requests")
    func stableTarget() throws {
        var saved = try profile(credential: false)
        let target = try #require(AIProviderRequestTarget(defaultProfile: saved, purpose: .textGeneration))
        #expect(target.endpoint.credentialID == nil)
        saved.displayName = "renamed"
        saved.lastValidatedAt = .now
        saved.endpoints[0].lastValidatedAt = .now
        #expect(target.matches(saved))
    }
}
