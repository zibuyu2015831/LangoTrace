import LangoTraceAI
import LangoTraceCore
import LangoTraceData
import LangoTraceUI

extension AppEnvironment {
    /// Material generation uses the same enabled text endpoint and request factory.
    /// The UI keeps only the projection and supplies each record's length at display time.
    static func makeRequestPreviewStore(databaseFactory: SharedAppDatabaseFactory) -> AIRequestPreviewStore {
        AIRequestPreviewStore {
            let repository = try GRDBAIProviderConfigurationRepository(database: databaseFactory.database())
            guard let endpoint = try await repository.loadDefaultProfile()?.textGenerationEndpointInput else {
                return nil
            }
            return .learningMaterialGeneration(endpoint: endpoint, lengthBucket: .short)
        }
    }
}
