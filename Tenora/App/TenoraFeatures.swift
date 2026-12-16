import Foundation

enum TenoraFeatures {
    #if TENORA_AGENT_BRIDGE_ENABLED
    static let agentBridgeEnabled = true
    #else
    static let agentBridgeEnabled = false
    #endif

    /// Production personal sync is still consent-gated in Data & Privacy. These switches
    /// make the proven coordinator available; they do not bypass sign-in, the verified
    /// safety backup, automatic source selection, or the competing-copy confirmation.
    static let personalSyncSetupEnabled = true
    static let personalSyncReadEnabled = true
    static let personalSyncWriteEnabled = true

    /// A second, deliberately awkward gate for the content-free signed-device validation
    /// tools. Release builds can never expose those testing controls.
    static let personalSyncDevelopmentArgument = "-enable-development-personal-sync"

    static var personalSyncDevelopmentEnabled: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(personalSyncDevelopmentArgument)
        #else
        false
        #endif
    }

    static var personalSyncSetupAvailable: Bool {
        personalSyncSetupEnabled || personalSyncDevelopmentEnabled
    }

    static var personalSyncExecutionAvailable: Bool {
        personalSyncDevelopmentEnabled
            || (personalSyncSetupEnabled
                && (personalSyncReadEnabled || personalSyncWriteEnabled))
    }
}
