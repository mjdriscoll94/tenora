import Foundation

enum TenoraFeatures {
    #if TENORA_AGENT_BRIDGE_ENABLED
    static let agentBridgeEnabled = true
    #else
    static let agentBridgeEnabled = false
    #endif

    /// Emergency gates remain off until reconciliation and multi-device tests pass.
    static let personalSyncSetupEnabled = false
    static let personalSyncReadEnabled = false
    static let personalSyncWriteEnabled = false

    /// A second, deliberately awkward gate for signed development-device testing.
    /// Release builds can never satisfy it, and a normal Debug launch remains local-only.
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
}
