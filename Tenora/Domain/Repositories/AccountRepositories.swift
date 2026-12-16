import Foundation

protocol AdultAuthenticationProvider {
    var isConfigured: Bool { get }
    var householdService: any HouseholdService { get }
    var householdTaskService: any HouseholdTaskService { get }
    var householdRoutineService: any HouseholdRoutineService { get }
    var personalSyncRemoteService: any PersonalSyncRemoteService { get }
    func restoreSession() async throws -> ProviderSession?
    func signInWithApple(_ credential: AppleIdentityCredential) async throws -> ProviderSession
    func resolveApplicationUser(for session: ProviderSession) async throws -> AuthenticatedAdult
    func signOut() async throws
}

extension AdultAuthenticationProvider {
    var householdService: any HouseholdService { UnconfiguredHouseholdService() }
    var householdTaskService: any HouseholdTaskService { UnconfiguredHouseholdTaskService() }
    var householdRoutineService: any HouseholdRoutineService { UnconfiguredHouseholdRoutineService() }
    var personalSyncRemoteService: any PersonalSyncRemoteService { UnconfiguredPersonalSyncRemoteService() }
}

protocol PersonalSyncRemoteService {
    func fetchPersonalSyncInventory() async throws -> PersonalSyncServerInventory
    func applyPersonalSyncBatch(_ batch: PersonalSyncBatch) async throws -> PersonalSyncBatchResult
    func readPersonalSyncChanges(afterRevision: Int64, limit: Int) async throws -> PersonalSyncChangePage
}

struct UnconfiguredPersonalSyncRemoteService: PersonalSyncRemoteService {
    func fetchPersonalSyncInventory() async throws -> PersonalSyncServerInventory {
        throw AccountAuthenticationError.notConfigured
    }

    func applyPersonalSyncBatch(_ batch: PersonalSyncBatch) async throws -> PersonalSyncBatchResult {
        throw AccountAuthenticationError.notConfigured
    }

    func readPersonalSyncChanges(afterRevision: Int64, limit: Int) async throws -> PersonalSyncChangePage {
        throw AccountAuthenticationError.notConfigured
    }
}

@MainActor
protocol ProfileAssociationRepository: AnyObject {
    func association(for accountUserID: UUID) -> LocalProfileAssociation?
    func association(for profileID: LocalProfileID) -> LocalProfileAssociation?
    func begin(accountUserID: UUID, profileID: LocalProfileID) throws
    func complete(accountUserID: UUID) throws -> LocalProfileAssociation
    func removePending(accountUserID: UUID)
}
