import Foundation
import LangoTraceCore

/// Non-secret routing information captured before a credential lookup or
/// multi-step request. A changed target requires a new user action.
public struct AIProviderRequestTarget: Sendable {
    public let endpoint: AIProviderEndpointInput
    private let credential: AIProviderCredentialKeychainReference?
    private let credentialUpdatedAt: Date?

    public init?(defaultProfile profile: AIProviderConfigurationProfile, purpose: AIProviderEndpointPurpose) {
        guard profile.isDefault, profile.deletedAt == nil else { return nil }
        let choices = profile.endpoints.filter { $0.isEnabled && $0.purpose == purpose }
        guard choices.count == 1, let selected = choices.first,
              selected.profileID.utf8.elementsEqual(profile.id.utf8) else { return nil }
        endpoint = selected.makeRequestInput()
        if let id = selected.credentialID {
            let matches = profile.credentials.filter { $0.id == id }
            guard matches.count == 1, let metadata = matches.first,
                  metadata.id.utf8.elementsEqual(id.utf8),
                  metadata.profileID.utf8.elementsEqual(profile.id.utf8),
                  metadata.cleanupState == .active, metadata.deletedAt == nil else { return nil }
            credential = AIProviderCredentialKeychainReference(metadata: metadata)
            credentialUpdatedAt = metadata.updatedAt
        } else {
            credential = nil
            credentialUpdatedAt = nil
        }
    }

    public func matches(_ profile: AIProviderConfigurationProfile?) -> Bool {
        guard let profile, let current = Self(defaultProfile: profile, purpose: endpoint.purpose),
              endpoint == current.endpoint, credential == current.credential,
              credentialUpdatedAt == current.credentialUpdatedAt else { return false }
        // Swift String equality accepts canonically equivalent Unicode. Routing
        // strings sent to the server and SQLite identities must match byte for byte.
        return identityBytes == current.identityBytes
    }

    private var identityBytes: [Data?] {
        [
            endpoint.id, endpoint.profileID, endpoint.providerPresetID, endpoint.baseURL,
            endpoint.modelName, endpoint.credentialID, credential?.service, credential?.account,
            credential?.accessGroup, credential?.accessibility,
        ].map { $0.map { Data($0.utf8) } }
    }
}

extension AIProviderEndpointConfiguration {
    func makeRequestInput() -> AIProviderEndpointInput {
        AIProviderEndpointInput(
            id: id,
            profileID: profileID,
            purpose: purpose,
            isEnabled: isEnabled,
            providerPresetID: providerPresetID,
            adapterKind: adapterKind,
            baseURL: baseURL,
            modelName: modelName,
            credentialID: credentialID,
            supportsImageInput: supportsImageInput,
            imageInputEnabled: imageInputEnabled,
            requestTimeoutSeconds: requestTimeoutSeconds
        )
    }
}
