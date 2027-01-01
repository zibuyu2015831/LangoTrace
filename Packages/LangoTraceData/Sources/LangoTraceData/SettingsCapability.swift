public enum CapabilityStatus: String, Equatable, Sendable {
    case ready
    case mockOnly
    case unavailable

    public var title: String {
        rawValue
    }
}

public struct SettingsCapability: Equatable, Identifiable, Sendable {
    public enum Kind: String, CaseIterable, Equatable, Hashable, Sendable {
        case companion
        case languageSpace
        case interfaceLanguage
        case appearance
        case aiProvider
        case sync
        case localData
        case privacy
        case importExport

        public var title: String {
            rawValue
        }

        public var systemImage: String {
            switch self {
            case .companion:
                "bubble.left.and.bubble.right"
            case .languageSpace:
                "text.badge.star"
            case .interfaceLanguage:
                "globe"
            case .appearance:
                "circle.lefthalf.filled"
            case .aiProvider:
                "sparkles"
            case .sync:
                "arrow.triangle.2.circlepath"
            case .localData:
                "externaldrive"
            case .privacy:
                "lock"
            case .importExport:
                "tray.and.arrow.down"
            }
        }
    }

    public let kind: Kind
    public let status: CapabilityStatus
    public let summary: String
    public let detail: String
    public let nextRequirement: String
    public let isReadOnly: Bool

    public var id: Kind {
        kind
    }

    public init(
        kind: Kind,
        status: CapabilityStatus,
        summary: String,
        detail: String,
        nextRequirement: String,
        isReadOnly: Bool = true
    ) {
        self.kind = kind
        self.status = status
        self.summary = summary
        self.detail = detail
        self.nextRequirement = nextRequirement
        self.isReadOnly = isReadOnly
    }
}

/// Static support for settings routes. Account state, local preferences and
/// provider health are projected separately without consulting this catalog.
enum SettingsCapabilityCatalog {
    static let live = SettingsCapability.Kind.allCases.map { capability($0, fixture: false) }
    static let fixture = SettingsCapability.Kind.allCases.map { capability($0, fixture: true) }

    private static func capability(_ kind: SettingsCapability.Kind, fixture: Bool) -> SettingsCapability {
        let status: CapabilityStatus = switch kind {
        case .sync: .unavailable
        case .importExport: fixture ? .unavailable : .ready
        case .languageSpace, .interfaceLanguage, .aiProvider, .localData: fixture ? .mockOnly : .ready
        case .companion, .appearance, .privacy: .ready
        }
        let baseKey = "settings.\(kind.rawValue)"
        return SettingsCapability(
            kind: kind,
            status: status,
            summary: "\(baseKey).summary",
            detail: "\(baseKey).detail",
            nextRequirement: "\(baseKey).nextRequirement",
            isReadOnly: fixture || kind != .importExport
        )
    }
}
