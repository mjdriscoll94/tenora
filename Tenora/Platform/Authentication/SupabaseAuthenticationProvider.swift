import Foundation
import Supabase

struct SupabaseAccountConfiguration: Equatable {
    let url: URL
    let publishableKey: String

    init?(bundle: Bundle = .main) {
        guard
            let rawURL = bundle.object(forInfoDictionaryKey: "TENORA_SUPABASE_URL") as? String,
            let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
            url.scheme == "https",
            url.host != nil,
            let rawKey = bundle.object(forInfoDictionaryKey: "TENORA_SUPABASE_PUBLISHABLE_KEY") as? String
        else { return nil }
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !key.contains("$(") else { return nil }
        self.url = url
        publishableKey = key
    }
}

final class SupabaseAuthenticationProvider: AdultAuthenticationProvider, HouseholdService, HouseholdTaskService, HouseholdRoutineService, PersonalSyncRemoteService {
    let isConfigured = true
    private let client: SupabaseClient
    var householdService: any HouseholdService { self }
    var householdTaskService: any HouseholdTaskService { self }
    var householdRoutineService: any HouseholdRoutineService { self }
    var personalSyncRemoteService: any PersonalSyncRemoteService { self }

    init(configuration: SupabaseAccountConfiguration) {
        // Supabase's supported Apple-platform default stores the session in Keychain.
        // Only the publishable client key is embedded in the app; service-role secrets
        // must never be provided here.
        client = SupabaseClient(
            supabaseURL: configuration.url,
            supabaseKey: configuration.publishableKey,
            options: SupabaseClientOptions(
                auth: .init(emitLocalSessionAsInitialSession: true)
            )
        )
    }

    func restoreSession() async throws -> ProviderSession? {
        guard client.auth.currentSession != nil else { return nil }
        do {
            return providerSession(try await client.auth.session)
        } catch {
            throw classify(error, restoring: true)
        }
    }

    func signInWithApple(_ credential: AppleIdentityCredential) async throws -> ProviderSession {
        do {
            let session = try await client.auth.signInWithIdToken(credentials: .init(
                provider: .apple,
                idToken: credential.identityToken,
                nonce: credential.rawNonce
            ))
            return providerSession(session)
        } catch {
            throw classify(error, restoring: false)
        }
    }

    func resolveApplicationUser(for session: ProviderSession) async throws -> AuthenticatedAdult {
        guard client.auth.currentSession?.user.id.uuidString == session.providerSubject else {
            throw AccountAuthenticationError.revoked
        }
        do {
            let identity: IdentityRow = try await client
                .from("user_identities")
                .select("user_id")
                .single()
                .execute()
                .value
            return AuthenticatedAdult(
                userID: identity.userID,
                provider: .supabase,
                providerSubject: session.providerSubject,
                email: session.email
            )
        } catch {
            throw classify(error, restoring: false)
        }
    }

    private struct IdentityRow: Decodable {
        let userID: UUID

        enum CodingKeys: String, CodingKey {
            case userID = "user_id"
        }
    }

    func signOut() async throws {
        do {
            try await client.auth.signOut(scope: .local)
        } catch {
            // The supported client removes the local Keychain session before making
            // the revocation request. If it is gone, this device is safely signed out.
            guard client.auth.currentSession != nil else { return }
            throw classify(error, restoring: false)
        }
    }

    func fetchPersonalSyncInventory() async throws -> PersonalSyncServerInventory {
        do {
            return try await client
                .rpc("personal_sync_inventory")
                .execute()
                .value
        } catch {
            throw personalSyncError(error, fallback: "Tenora couldn't check this account's cloud copy.")
        }
    }

    func applyPersonalSyncBatch(_ batch: PersonalSyncBatch) async throws -> PersonalSyncBatchResult {
        do {
            return try await client
                .rpc(
                    "apply_personal_sync_batch",
                    params: PersonalSyncBatchParameters(batch: batch)
                )
                .execute()
                .value
        } catch {
            throw personalSyncError(error, fallback: "Tenora couldn't safely send that sync batch.")
        }
    }

    func readPersonalSyncChanges(afterRevision: Int64, limit: Int) async throws -> PersonalSyncChangePage {
        do {
            return try await client
                .rpc(
                    "read_personal_sync_changes",
                    params: PersonalSyncChangeParameters(afterRevision: afterRevision, limit: limit)
                )
                .execute()
                .value
        } catch {
            throw personalSyncError(error, fallback: "Tenora couldn't read your private cloud changes.")
        }
    }

    func fetchHousehold(for adult: AuthenticatedAdult) async throws -> HouseholdSnapshot? {
        do {
            let _: Bool = try await client
                .rpc("expire_household_ownership_transfer")
                .execute()
                .value
            let households: [HouseholdRow] = try await client
                .from("households")
                .select("id,name")
                .limit(1)
                .execute()
                .value

            let profiles: [AccountProfileRow] = try await client
                .from("account_profiles")
                .select("user_id,display_name")
                .execute()
                .value
            let names = Dictionary(uniqueKeysWithValues: profiles.compactMap { profile in
                profile.displayName.map { (profile.userID, $0) }
            })
            guard let household = households.first else { return nil }

            let memberships: [MembershipRow] = try await client
                .from("household_memberships")
                .select("id,user_id,role,status,joined_at")
                .eq("household_id", value: household.id)
                .order("joined_at", ascending: true)
                .execute()
                .value

            let transfers: [OwnershipTransferRow] = try await client
                .from("household_ownership_transfers")
                .select("id,household_id,requested_by,recipient_user_id,status,expires_at,created_at")
                .eq("household_id", value: household.id)
                .eq("status", value: HouseholdOwnershipTransferStatus.pending.rawValue)
                .limit(1)
                .execute()
                .value

            let invitations: [InvitationRow] = try await client
                .from("household_invitations")
                .select("id,recipient_email,role,status,expires_at")
                .eq("household_id", value: household.id)
                .eq("status", value: HouseholdInvitationStatus.pending.rawValue)
                .order("created_at", ascending: false)
                .execute()
                .value

            return HouseholdSnapshot(
                id: household.id,
                name: household.name,
                currentUserID: adult.userID,
                memberships: memberships.map { $0.model(displayName: names[$0.userID]) },
                invitations: invitations.map(\.model),
                ownershipTransfer: transfers.first?.model
            )
        } catch {
            throw householdError(error, fallback: "Tenora couldn't load your household. Please try again.")
        }
    }

    func createHousehold(named name: String, memberName: String, for adult: AuthenticatedAdult) async throws -> HouseholdSnapshot {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...100).contains(normalizedName.count) else { throw HouseholdServiceError.invalidName }
        try await setMemberName(memberName)
        do {
            // Do not request the inserted row here. The owner's membership is created
            // by an AFTER INSERT trigger, and the household SELECT policy depends on
            // that membership. Asking PostgREST for a representation evaluates the
            // SELECT policy before the trigger-created membership is visible and rolls
            // the otherwise-valid insert back under RLS.
            try await client
                .from("households")
                .insert(CreateHouseholdPayload(name: normalizedName, createdBy: adult.userID))
                .execute()
            guard let household = try await fetchHousehold(for: adult) else {
                throw HouseholdServiceError.service("The household was created, but Tenora couldn't reload it.")
            }
            return household
        } catch let error as HouseholdServiceError {
            throw error
        } catch {
            throw householdError(error, fallback: "Tenora couldn't create the household. Please try again.")
        }
    }

    func createInvitation(email: String?, role: HouseholdRole) async throws -> CreatedHouseholdInvitation {
        do {
            let rows: [CreatedInvitationRow] = try await client
                .rpc(
                    "create_household_invitation",
                    params: CreateInvitationParameters(
                        recipientEmail: email?.trimmingCharacters(in: .whitespacesAndNewlines),
                        role: role.rawValue,
                        expiresInHours: 168
                    )
                )
                .execute()
                .value
            guard let row = rows.first else {
                throw HouseholdServiceError.service("Tenora didn't receive an invitation code. Please try again.")
            }
            return CreatedHouseholdInvitation(id: row.id, token: row.token, expiresAt: row.expiresAt)
        } catch let error as HouseholdServiceError {
            throw error
        } catch {
            throw householdError(error, fallback: "Tenora couldn't create that invitation. Please try again.")
        }
    }

    func previewInvitation(token: String) async throws -> HouseholdInvitationPreview? {
        do {
            let rows: [InvitationPreviewRow] = try await client
                .rpc("preview_household_invitation", params: InvitationTokenParameters(token: token))
                .execute()
                .value
            return rows.first?.model
        } catch {
            throw householdError(error, fallback: "Tenora couldn't check that invitation. Please try again.")
        }
    }

    func acceptInvitation(token: String, memberName: String, for adult: AuthenticatedAdult) async throws -> HouseholdSnapshot {
        do {
            let rows: [AcceptedHouseholdRow] = try await client
                .rpc(
                    "accept_household_invitation",
                    params: AcceptInvitationParameters(token: token, displayName: memberName)
                )
                .execute()
                .value
            guard !rows.isEmpty, let household = try await fetchHousehold(for: adult) else {
                throw HouseholdServiceError.service("The invitation was accepted, but Tenora couldn't reload the household.")
            }
            return household
        } catch let error as HouseholdServiceError {
            throw error
        } catch {
            throw householdError(error, fallback: "Tenora couldn't accept that invitation. Please try again.")
        }
    }

    func setMemberName(_ name: String) async throws {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...100).contains(normalized.count) else { throw HouseholdServiceError.invalidMemberName }
        do {
            let _: String = try await client
                .rpc("set_household_member_name", params: MemberNameParameters(displayName: normalized))
                .execute()
                .value
        } catch let error as HouseholdServiceError {
            throw error
        } catch {
            throw householdError(error, fallback: "Tenora couldn't save your name. Please try again.")
        }
    }

    func requestOwnershipTransfer(to recipientUserID: UUID) async throws {
        try await runOwnershipCommand(
            "request_household_ownership_transfer",
            params: RecipientParameters(recipientUserID: recipientUserID),
            fallback: "Tenora couldn't request that ownership transfer. Please try again."
        )
    }

    func cancelOwnershipTransfer(id: UUID) async throws {
        try await runOwnershipCommand(
            "cancel_household_ownership_transfer",
            params: TransferParameters(transferID: id),
            fallback: "Tenora couldn't cancel that ownership transfer. Please refresh and try again."
        )
    }

    func declineOwnershipTransfer(id: UUID) async throws {
        try await runOwnershipCommand(
            "decline_household_ownership_transfer",
            params: TransferParameters(transferID: id),
            fallback: "Tenora couldn't decline that ownership transfer. Please refresh and try again."
        )
    }

    func acceptOwnershipTransfer(id: UUID) async throws {
        try await runOwnershipCommand(
            "accept_household_ownership_transfer",
            params: TransferParameters(transferID: id),
            fallback: "Tenora couldn't accept that ownership transfer. Please refresh and try again."
        )
    }

    private func runOwnershipCommand<Parameters: Encodable>(
        _ function: String,
        params: Parameters,
        fallback: String
    ) async throws {
        do {
            let didChange: Bool = try await client.rpc(function, params: params).execute().value
            guard didChange else {
                throw HouseholdServiceError.service("That ownership transfer is no longer pending. Household details were refreshed.")
            }
        } catch let error as HouseholdServiceError {
            throw error
        } catch {
            throw householdError(error, fallback: fallback)
        }
    }

    func revokeInvitation(id: UUID) async throws {
        do {
            let _: Bool = try await client
                .rpc("revoke_household_invitation", params: RevokeInvitationParameters(id: id))
                .execute()
                .value
        } catch {
            throw householdError(error, fallback: "Tenora couldn't revoke that invitation. Please try again.")
        }
    }

    func leaveHousehold() async throws {
        do {
            let didLeave: Bool = try await client
                .rpc("leave_household")
                .execute()
                .value
            guard didLeave else {
                throw HouseholdServiceError.service("You are not an active member of a household.")
            }
        } catch let error as HouseholdServiceError {
            throw error
        } catch {
            throw householdError(error, fallback: "Tenora couldn't leave the household. Please try again.")
        }
    }

    func closeHousehold() async throws {
        do {
            let didClose: Bool = try await client
                .rpc("close_household")
                .execute()
                .value
            guard didClose else {
                throw HouseholdServiceError.service("This household is no longer active.")
            }
        } catch let error as HouseholdServiceError {
            throw error
        } catch {
            throw householdError(error, fallback: "Tenora couldn't close the household. Please try again.")
        }
    }

    func fetchHouseholdTasks(householdID: UUID) async throws -> [HouseholdTask] {
        do {
            let tasks: [HouseholdTask] = try await client
                .from("household_tasks")
                .select(Self.householdTaskColumns)
                .eq("household_id", value: householdID)
                .is("deleted_at", value: nil)
                .order("created_at", ascending: false)
                .execute()
                .value
            return tasks
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't load household tasks. Please try again.")
        }
    }

    func createHouseholdTask(_ task: NewHouseholdTask) async throws -> HouseholdTask {
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(title.count) else { throw HouseholdTaskServiceError.invalidTitle }
        do {
            let rows: [HouseholdTask] = try await client
                .from("household_tasks")
                .insert(CreateHouseholdTaskPayload(
                    householdID: task.householdID,
                    title: title,
                    notes: task.notes.trimmingCharacters(in: .whitespacesAndNewlines),
                    status: HouseholdTaskStatus.inbox,
                    priority: task.priority,
                    dueAt: task.dueAt,
                    assignedTo: task.assignedTo
                ), returning: .representation)
                .select(Self.householdTaskColumns)
                .execute()
                .value
            guard let created = rows.first else {
                throw HouseholdTaskServiceError.service("The shared task was created, but Tenora couldn't reload it.")
            }
            return created
        } catch let error as HouseholdTaskServiceError {
            throw error
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't create that household task. Please try again.")
        }
    }

    func updateHouseholdTask(_ task: HouseholdTask, with update: HouseholdTaskUpdate) async throws -> HouseholdTask {
        let title = update.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(title.count) else { throw HouseholdTaskServiceError.invalidTitle }
        do {
            let rows: [HouseholdTask] = try await client
                .from("household_tasks")
                .update(UpdateHouseholdTaskPayload(
                    title: title,
                    notes: update.notes.trimmingCharacters(in: .whitespacesAndNewlines),
                    priority: update.priority,
                    dueAt: update.dueAt,
                    assignedTo: update.assignedTo
                ))
                .eq("id", value: task.id)
                .eq("household_id", value: task.householdID)
                .eq("version", value: task.version)
                .select(Self.householdTaskColumns)
                .execute()
                .value
            guard let updated = rows.first else { throw HouseholdTaskServiceError.changedElsewhere }
            return updated
        } catch let error as HouseholdTaskServiceError {
            throw error
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't save those household task changes. Please try again.")
        }
    }

    func setHouseholdTaskCompleted(_ task: HouseholdTask, completed: Bool) async throws -> HouseholdTask {
        do {
            let rows: [HouseholdTask] = try await client
                .from("household_tasks")
                .update(UpdateHouseholdTaskStatusPayload(status: completed ? .completed : .inbox))
                .eq("id", value: task.id)
                .eq("household_id", value: task.householdID)
                .eq("version", value: task.version)
                .select(Self.householdTaskColumns)
                .execute()
                .value
            guard let updated = rows.first else { throw HouseholdTaskServiceError.changedElsewhere }
            return updated
        } catch let error as HouseholdTaskServiceError {
            throw error
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't update that household task. Please try again.")
        }
    }

    func archiveHouseholdTask(_ task: HouseholdTask) async throws {
        do {
            let rows: [HouseholdTaskIDRow] = try await client
                .from("household_tasks")
                .update(ArchiveHouseholdTaskPayload(deletedAt: Date()))
                .eq("id", value: task.id)
                .eq("household_id", value: task.householdID)
                .eq("version", value: task.version)
                .select("id")
                .execute()
                .value
            guard !rows.isEmpty else { throw HouseholdTaskServiceError.changedElsewhere }
        } catch let error as HouseholdTaskServiceError {
            throw error
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't remove that household task. Please try again.")
        }
    }

    func fetchHouseholdTaskEvents(taskID: UUID, householdID: UUID) async throws -> [HouseholdTaskEvent] {
        do {
            let events: [HouseholdTaskEvent] = try await client
                .from("household_task_events")
                .select(Self.householdTaskEventColumns)
                .eq("task_id", value: taskID)
                .eq("household_id", value: householdID)
                .order("occurred_at", ascending: false)
                .execute()
                .value
            return events
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't load this task's activity. Please try again.")
        }
    }

    func fetchHouseholdTaskComments(taskID: UUID, householdID: UUID) async throws -> [HouseholdTaskComment] {
        do {
            let comments: [HouseholdTaskComment] = try await client
                .from("household_task_comments")
                .select(Self.householdTaskCommentColumns)
                .eq("task_id", value: taskID)
                .eq("household_id", value: householdID)
                .order("created_at", ascending: true)
                .execute()
                .value
            return comments
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't load this task's comments. Please try again.")
        }
    }

    func addHouseholdTaskComment(taskID: UUID, householdID: UUID, body: String) async throws -> HouseholdTaskComment {
        let normalizedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...2_000).contains(normalizedBody.count) else {
            throw HouseholdTaskServiceError.invalidComment
        }
        do {
            let comments: [HouseholdTaskComment] = try await client
                .from("household_task_comments")
                .insert(CreateHouseholdTaskCommentPayload(
                    taskID: taskID,
                    householdID: householdID,
                    body: normalizedBody
                ), returning: .representation)
                .select(Self.householdTaskCommentColumns)
                .execute()
                .value
            guard let comment = comments.first else {
                throw HouseholdTaskServiceError.service("The comment was added, but Tenora couldn't reload it.")
            }
            return comment
        } catch let error as HouseholdTaskServiceError {
            throw error
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't add that comment. Please try again.")
        }
    }

    func fetchHouseholdTaskAttentionPreferences(householdID: UUID) async throws -> [HouseholdTaskAttentionPreference] {
        do {
            let preferences: [HouseholdTaskAttentionPreference] = try await client
                .from("household_task_preferences")
                .select(Self.householdTaskAttentionPreferenceColumns)
                .eq("household_id", value: householdID)
                .order("updated_at", ascending: false)
                .execute()
                .value
            return preferences
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't load your household task attention choices. Please try again.")
        }
    }

    func setHouseholdTaskKeepInFront(
        _ task: HouseholdTask,
        until: Date?
    ) async throws -> HouseholdTaskAttentionPreference? {
        do {
            let preferences: [HouseholdTaskAttentionPreference] = try await client
                .rpc(
                    "set_household_task_attention",
                    params: HouseholdTaskAttentionParameters(
                        taskID: task.id,
                        householdID: task.householdID,
                        keepInFrontUntil: until
                    )
                )
                .execute()
                .value
            guard until != nil else { return nil }
            guard let preference = preferences.first else {
                throw HouseholdTaskServiceError.service("Tenora saved your attention choice, but couldn't reload it.")
            }
            return preference
        } catch let error as HouseholdTaskServiceError {
            throw error
        } catch {
            throw householdTaskError(error, fallback: "Tenora couldn't update your attention choice. Please try again.")
        }
    }

    func fetchHouseholdRoutines(householdID: UUID) async throws -> [HouseholdRoutine] {
        do {
            let routines: [HouseholdRoutine] = try await client
                .from("household_routines")
                .select(Self.householdRoutineColumns)
                .eq("household_id", value: householdID)
                .is("archived_at", value: nil)
                .order("created_at", ascending: false)
                .execute()
                .value
            return routines
        } catch {
            throw householdRoutineError(error, fallback: "Tenora couldn't load household routines. Please try again.")
        }
    }

    func fetchHouseholdRoutineCompletions(
        householdID: UUID,
        from occurrenceDate: String,
        through endOccurrenceDate: String
    ) async throws -> [HouseholdRoutineCompletion] {
        do {
            let completions: [HouseholdRoutineCompletion] = try await client
                .from("household_routine_completions")
                .select(Self.householdRoutineCompletionColumns)
                .eq("household_id", value: householdID)
                .gte("occurrence_date", value: occurrenceDate)
                .lte("occurrence_date", value: endOccurrenceDate)
                .order("completed_at", ascending: false)
                .execute()
                .value
            return completions
        } catch {
            throw householdRoutineError(error, fallback: "Tenora couldn't load routine history. Please try again.")
        }
    }

    func fetchHouseholdRoutineCompletionHistory(
        routineID: UUID,
        householdID: UUID
    ) async throws -> [HouseholdRoutineCompletion] {
        do {
            let pageSize = 500
            var offset = 0
            var history: [HouseholdRoutineCompletion] = []
            while true {
                let page: [HouseholdRoutineCompletion] = try await client
                    .from("household_routine_completions")
                    .select(Self.householdRoutineCompletionColumns)
                    .eq("routine_id", value: routineID)
                    .eq("household_id", value: householdID)
                    .order("occurrence_date", ascending: false)
                    .order("completed_at", ascending: false)
                    .order("id", ascending: false)
                    .range(from: offset, to: offset + pageSize - 1)
                    .execute()
                    .value
                history.append(contentsOf: page)
                guard page.count == pageSize else { return history }
                offset += pageSize
            }
        } catch {
            throw householdRoutineError(error, fallback: "Tenora couldn't load this routine's history. Please try again.")
        }
    }

    func createHouseholdRoutine(_ routine: NewHouseholdRoutine) async throws -> HouseholdRoutine {
        let title = routine.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = routine.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let weekdays = Array(Set(routine.weekdays.filter { (1...7).contains($0) })).sorted()
        guard (1...200).contains(title.count) else { throw HouseholdRoutineServiceError.invalidTitle }
        guard notes.count <= 4_000 else { throw HouseholdRoutineServiceError.invalidNotes }
        guard !weekdays.isEmpty else { throw HouseholdRoutineServiceError.invalidSchedule }
        do {
            let rows: [HouseholdRoutine] = try await client
                .from("household_routines")
                .insert(CreateHouseholdRoutinePayload(
                    householdID: routine.householdID,
                    title: title,
                    notes: notes,
                    weekdays: weekdays,
                    assignedTo: routine.assignedTo
                ), returning: .representation)
                .select(Self.householdRoutineColumns)
                .execute()
                .value
            guard let created = rows.first else {
                throw HouseholdRoutineServiceError.service("The routine was created, but Tenora couldn't reload it.")
            }
            return created
        } catch let error as HouseholdRoutineServiceError {
            throw error
        } catch {
            throw householdRoutineError(error, fallback: "Tenora couldn't create that household routine. Please try again.")
        }
    }

    func updateHouseholdRoutine(
        _ routine: HouseholdRoutine,
        with update: HouseholdRoutineUpdate
    ) async throws -> HouseholdRoutine {
        let title = update.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = update.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let weekdays = Array(Set(update.weekdays.filter { (1...7).contains($0) })).sorted()
        guard (1...200).contains(title.count) else { throw HouseholdRoutineServiceError.invalidTitle }
        guard notes.count <= 4_000 else { throw HouseholdRoutineServiceError.invalidNotes }
        guard !weekdays.isEmpty else { throw HouseholdRoutineServiceError.invalidSchedule }
        do {
            let rows: [HouseholdRoutine] = try await client
                .from("household_routines")
                .update(UpdateHouseholdRoutinePayload(
                    title: title,
                    notes: notes,
                    weekdays: weekdays,
                    assignedTo: update.assignedTo
                ))
                .eq("id", value: routine.id)
                .eq("household_id", value: routine.householdID)
                .eq("version", value: routine.version)
                .select(Self.householdRoutineColumns)
                .execute()
                .value
            guard let updated = rows.first else { throw HouseholdRoutineServiceError.changedElsewhere }
            return updated
        } catch let error as HouseholdRoutineServiceError {
            throw error
        } catch {
            throw householdRoutineError(error, fallback: "Tenora couldn't save that routine. Please try again.")
        }
    }

    func setHouseholdRoutineStatus(
        _ routine: HouseholdRoutine,
        status: HouseholdRoutineStatus
    ) async throws -> HouseholdRoutine {
        do {
            let rows: [HouseholdRoutine] = try await client
                .from("household_routines")
                .update(UpdateHouseholdRoutineStatusPayload(status: status))
                .eq("id", value: routine.id)
                .eq("household_id", value: routine.householdID)
                .eq("version", value: routine.version)
                .select(Self.householdRoutineColumns)
                .execute()
                .value
            guard let updated = rows.first else { throw HouseholdRoutineServiceError.changedElsewhere }
            return updated
        } catch let error as HouseholdRoutineServiceError {
            throw error
        } catch {
            throw householdRoutineError(error, fallback: "Tenora couldn't update that routine. Please try again.")
        }
    }

    func completeHouseholdRoutine(
        _ routine: HouseholdRoutine,
        occurrenceDate: String
    ) async throws -> HouseholdRoutineCompletion {
        do {
            let rows: [HouseholdRoutineCompletion] = try await client
                .from("household_routine_completions")
                .insert(CreateHouseholdRoutineCompletionPayload(
                    routineID: routine.id,
                    householdID: routine.householdID,
                    occurrenceDate: occurrenceDate
                ), returning: .representation)
                .select(Self.householdRoutineCompletionColumns)
                .execute()
                .value
            guard let completion = rows.first else {
                throw HouseholdRoutineServiceError.service("The routine was completed, but Tenora couldn't reload it.")
            }
            return completion
        } catch let error as HouseholdRoutineServiceError {
            throw error
        } catch {
            throw householdRoutineError(error, fallback: "Tenora couldn't complete that routine. Please try again.")
        }
    }

    func reopenHouseholdRoutine(_ routine: HouseholdRoutine, occurrenceDate: String) async throws {
        do {
            let rows: [HouseholdRoutineCompletionIDRow] = try await client
                .from("household_routine_completions")
                .delete()
                .eq("routine_id", value: routine.id)
                .eq("household_id", value: routine.householdID)
                .eq("occurrence_date", value: occurrenceDate)
                .select("id")
                .execute()
                .value
            guard !rows.isEmpty else {
                throw HouseholdRoutineServiceError.service("That routine was already reopened. Refresh to see the latest status.")
            }
        } catch let error as HouseholdRoutineServiceError {
            throw error
        } catch {
            throw householdRoutineError(error, fallback: "Tenora couldn't reopen that routine. Please try again.")
        }
    }

    func archiveHouseholdRoutine(_ routine: HouseholdRoutine) async throws {
        do {
            let rows: [HouseholdRoutineCompletionIDRow] = try await client
                .from("household_routines")
                .update(ArchiveHouseholdRoutinePayload(archivedAt: Date()))
                .eq("id", value: routine.id)
                .eq("household_id", value: routine.householdID)
                .eq("version", value: routine.version)
                .select("id")
                .execute()
                .value
            guard !rows.isEmpty else { throw HouseholdRoutineServiceError.changedElsewhere }
        } catch let error as HouseholdRoutineServiceError {
            throw error
        } catch {
            throw householdRoutineError(error, fallback: "Tenora couldn't archive that routine. Please try again.")
        }
    }

    private static let householdTaskColumns = "id,household_id,title,notes,status,priority,due_at,scheduled_at,estimated_duration_minutes,assigned_to,created_by,updated_by,completed_by,completed_at,version,created_at,updated_at,deleted_at"
    private static let householdTaskEventColumns = "id,task_id,household_id,actor_user_id,event_type,task_version,occurred_at"
    private static let householdTaskCommentColumns = "id,task_id,household_id,author_user_id,body,created_at"
    private static let householdTaskAttentionPreferenceColumns = "task_id,household_id,user_id,keep_in_front_until,created_at,updated_at"
    private static let householdRoutineColumns = "id,household_id,title,notes,status,weekdays,assigned_to,created_by,updated_by,version,created_at,updated_at,archived_at"
    private static let householdRoutineCompletionColumns = "id,routine_id,household_id,occurrence_date,completed_by,completed_at"

    private func providerSession(_ session: Session) -> ProviderSession {
        ProviderSession(providerSubject: session.user.id.uuidString, email: session.user.email)
    }

    private func classify(_ error: Error, restoring: Bool) -> AccountAuthenticationError {
        if let urlError = error as? URLError,
           [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost].contains(urlError.code) {
            return .networkUnavailable
        }
        if let authError = error as? AuthError {
            switch authError.errorCode {
            case .sessionNotFound, .refreshTokenNotFound, .refreshTokenAlreadyUsed, .userNotFound:
                return .revoked
            case .badJWT, .invalidJWT:
                return restoring ? .expired : .invalidCredential
            default:
                return restoring ? .expired : .invalidCredential
            }
        }
        return .service("Tenora couldn't complete account sign-in. Your local data was not changed.")
    }

    private func householdError(_ error: Error, fallback: String) -> HouseholdServiceError {
        let detail = "\(error)".lowercased()
        if detail.contains("jwt") || detail.contains("session") || detail.contains("authentication required") {
            return .signInRequired
        }
        if detail.contains("invitation is invalid") {
            return .invalidInvitation
        }
        if detail.contains("invitation has expired") {
            return .service("That invitation has expired. Ask a household manager for a new one.")
        }
        if detail.contains("invitation is no longer available") {
            return .service("That invitation has already been used or revoked.")
        }
        if detail.contains("current household") {
            return .service("Leave your current household before joining another one.")
        }
        if detail.contains("owners must transfer ownership") {
            return .service("Transfer household ownership before leaving.")
        }
        if detail.contains("other active members must leave") {
            return .service("Every other adult must leave before the household can be closed.")
        }
        if detail.contains("household owner permission required") {
            return .service("Only the household owner can close the household.")
        }
        if detail.contains("member name must be") || detail.contains("add your name") {
            return .invalidMemberName
        }
        if detail.contains("already uses that name") {
            return .service("Another adult in this household already uses that name.")
        }
        if detail.contains("already pending") {
            return .service("An ownership transfer is already pending.")
        }
        if detail.contains("both adults must add their names") {
            return .service("Both adults need names before ownership can be transferred.")
        }
        if detail.contains("row-level security") || detail.contains("42501") {
            return .service("Tenora couldn't verify your household access. Sign out, sign back in, and try again.")
        }
        if detail.contains("pending_email") || detail.contains("duplicate key") {
            return .service("There is already an active invitation for that email address.")
        }
        return .service(fallback)
    }

    private func householdTaskError(_ error: Error, fallback: String) -> HouseholdTaskServiceError {
        let detail = "\(error)".lowercased()
        if detail.contains("row-level security") || detail.contains("42501") {
            return .service("Tenora couldn't verify your access to that household task. Refresh your household and try again.")
        }
        if detail.contains("assignee must be an active household member") {
            return .service("That person is no longer an active household member. Choose someone else.")
        }
        return .service(fallback)
    }

    private func householdRoutineError(_ error: Error, fallback: String) -> HouseholdRoutineServiceError {
        let detail = "\(error)".lowercased()
        if detail.contains("row-level security") || detail.contains("42501") {
            return .service("Tenora couldn't verify your access to that household routine. Refresh your household and try again.")
        }
        if detail.contains("assignee must be an active household member") {
            return .service("That person is no longer an active household member. Choose someone else.")
        }
        if detail.contains("duplicate key") || detail.contains("23505") {
            return .service("That routine is already marked complete for this day.")
        }
        if detail.contains("routine is not scheduled") {
            return .service("This routine is not scheduled for that day.")
        }
        return .service(fallback)
    }

    private func personalSyncError(_ error: Error, fallback: String) -> AccountAuthenticationError {
        let detail = "\(error)".lowercased()
        if detail.contains("jwt") || detail.contains("session") || detail.contains("42501") {
            return .expired
        }
        if let urlError = error as? URLError,
           [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost].contains(urlError.code) {
            return .networkUnavailable
        }
        return .service(fallback)
    }

    private struct HouseholdRow: Decodable {
        let id: UUID
        let name: String
    }

    private struct MembershipRow: Decodable {
        let id: UUID
        let userID: UUID
        let role: HouseholdRole
        let status: HouseholdMembershipStatus
        let joinedAt: Date

        func model(displayName: String?) -> HouseholdMembership {
            HouseholdMembership(
                id: id,
                userID: userID,
                role: role,
                status: status,
                joinedAt: joinedAt,
                displayName: displayName
            )
        }

        enum CodingKeys: String, CodingKey {
            case id, role, status
            case userID = "user_id"
            case joinedAt = "joined_at"
        }
    }

    private struct AccountProfileRow: Decodable {
        let userID: UUID
        let displayName: String?

        enum CodingKeys: String, CodingKey {
            case userID = "user_id"
            case displayName = "display_name"
        }
    }

    private struct OwnershipTransferRow: Decodable {
        let id: UUID
        let householdID: UUID
        let requestedBy: UUID
        let recipientUserID: UUID
        let status: HouseholdOwnershipTransferStatus
        let expiresAt: Date
        let createdAt: Date

        var model: HouseholdOwnershipTransfer {
            HouseholdOwnershipTransfer(
                id: id,
                householdID: householdID,
                requestedBy: requestedBy,
                recipientUserID: recipientUserID,
                status: status,
                expiresAt: expiresAt,
                createdAt: createdAt
            )
        }

        enum CodingKeys: String, CodingKey {
            case id, status
            case householdID = "household_id"
            case requestedBy = "requested_by"
            case recipientUserID = "recipient_user_id"
            case expiresAt = "expires_at"
            case createdAt = "created_at"
        }
    }

    private struct InvitationRow: Decodable {
        let id: UUID
        let recipientEmail: String?
        let role: HouseholdRole
        let status: HouseholdInvitationStatus
        let expiresAt: Date

        var model: HouseholdInvitation {
            HouseholdInvitation(id: id, recipientEmail: recipientEmail, role: role, status: status, expiresAt: expiresAt)
        }

        enum CodingKeys: String, CodingKey {
            case id, role, status
            case recipientEmail = "recipient_email"
            case expiresAt = "expires_at"
        }
    }

    private struct CreateHouseholdPayload: Encodable {
        let name: String
        let createdBy: UUID

        enum CodingKeys: String, CodingKey {
            case name
            case createdBy = "created_by"
        }
    }

    private struct CreateHouseholdTaskPayload: Encodable {
        let householdID: UUID
        let title: String
        let notes: String
        let status: HouseholdTaskStatus
        let priority: HouseholdTaskPriority
        let dueAt: Date?
        let assignedTo: UUID?

        enum CodingKeys: String, CodingKey {
            case title, notes, status, priority
            case householdID = "household_id"
            case dueAt = "due_at"
            case assignedTo = "assigned_to"
        }
    }

    private struct HouseholdTaskIDRow: Decodable {
        let id: UUID
    }

    private struct CreateHouseholdTaskCommentPayload: Encodable {
        let taskID: UUID
        let householdID: UUID
        let body: String

        enum CodingKeys: String, CodingKey {
            case body
            case taskID = "task_id"
            case householdID = "household_id"
        }
    }

    private struct HouseholdTaskAttentionParameters: Encodable {
        let taskID: UUID
        let householdID: UUID
        let keepInFrontUntil: Date?

        enum CodingKeys: String, CodingKey {
            case taskID = "p_task_id"
            case householdID = "p_household_id"
            case keepInFrontUntil = "p_keep_in_front_until"
        }
    }

    private struct UpdateHouseholdTaskPayload: Encodable {
        let title: String
        let notes: String
        let priority: HouseholdTaskPriority
        let dueAt: Date?
        let assignedTo: UUID?

        enum CodingKeys: String, CodingKey {
            case title, notes, priority
            case dueAt = "due_at"
            case assignedTo = "assigned_to"
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(title, forKey: .title)
            try container.encode(notes, forKey: .notes)
            try container.encode(priority, forKey: .priority)
            if let dueAt {
                try container.encode(dueAt, forKey: .dueAt)
            } else {
                try container.encodeNil(forKey: .dueAt)
            }
            if let assignedTo {
                try container.encode(assignedTo, forKey: .assignedTo)
            } else {
                try container.encodeNil(forKey: .assignedTo)
            }
        }
    }

    private struct UpdateHouseholdTaskStatusPayload: Encodable {
        let status: HouseholdTaskStatus
    }

    private struct ArchiveHouseholdTaskPayload: Encodable {
        let deletedAt: Date
        enum CodingKeys: String, CodingKey { case deletedAt = "deleted_at" }
    }

    private struct CreateHouseholdRoutinePayload: Encodable {
        let householdID: UUID
        let title: String
        let notes: String
        let weekdays: [Int]
        let assignedTo: UUID?

        enum CodingKeys: String, CodingKey {
            case title, notes, weekdays
            case householdID = "household_id"
            case assignedTo = "assigned_to"
        }
    }

    private struct UpdateHouseholdRoutineStatusPayload: Encodable {
        let status: HouseholdRoutineStatus
    }

    private struct UpdateHouseholdRoutinePayload: Encodable {
        let title: String
        let notes: String
        let weekdays: [Int]
        let assignedTo: UUID?

        enum CodingKeys: String, CodingKey {
            case title, notes, weekdays
            case assignedTo = "assigned_to"
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(title, forKey: .title)
            try container.encode(notes, forKey: .notes)
            try container.encode(weekdays, forKey: .weekdays)
            if let assignedTo {
                try container.encode(assignedTo, forKey: .assignedTo)
            } else {
                try container.encodeNil(forKey: .assignedTo)
            }
        }
    }

    private struct ArchiveHouseholdRoutinePayload: Encodable {
        let archivedAt: Date
        enum CodingKeys: String, CodingKey { case archivedAt = "archived_at" }
    }

    private struct CreateHouseholdRoutineCompletionPayload: Encodable {
        let routineID: UUID
        let householdID: UUID
        let occurrenceDate: String

        enum CodingKeys: String, CodingKey {
            case routineID = "routine_id"
            case householdID = "household_id"
            case occurrenceDate = "occurrence_date"
        }
    }

    private struct HouseholdRoutineCompletionIDRow: Decodable {
        let id: UUID
    }

    private struct CreateInvitationParameters: Encodable {
        let recipientEmail: String?
        let role: String
        let expiresInHours: Int

        enum CodingKeys: String, CodingKey {
            case recipientEmail = "p_recipient_email"
            case role = "p_role"
            case expiresInHours = "p_expires_in_hours"
        }
    }

    private struct InvitationTokenParameters: Encodable {
        let token: String
        enum CodingKeys: String, CodingKey { case token = "p_invitation_token" }
    }

    private struct AcceptInvitationParameters: Encodable {
        let token: String
        let displayName: String
        enum CodingKeys: String, CodingKey {
            case token = "p_invitation_token"
            case displayName = "p_display_name"
        }
    }

    private struct MemberNameParameters: Encodable {
        let displayName: String
        enum CodingKeys: String, CodingKey { case displayName = "p_display_name" }
    }

    private struct RecipientParameters: Encodable {
        let recipientUserID: UUID
        enum CodingKeys: String, CodingKey { case recipientUserID = "p_recipient_user_id" }
    }

    private struct TransferParameters: Encodable {
        let transferID: UUID
        enum CodingKeys: String, CodingKey { case transferID = "p_transfer_id" }
    }

    private struct RevokeInvitationParameters: Encodable {
        let id: UUID
        enum CodingKeys: String, CodingKey { case id = "p_invitation_id" }
    }

    private struct PersonalSyncBatchParameters: Encodable {
        let batchID: UUID
        let preparationID: UUID
        let schemaVersion: Int
        let mutations: [PersonalSyncServerMutation]

        init(batch: PersonalSyncBatch) {
            batchID = batch.batchID
            preparationID = batch.preparationID
            schemaVersion = batch.schemaVersion
            mutations = batch.mutations
        }

        enum CodingKeys: String, CodingKey {
            case batchID = "p_batch_id"
            case preparationID = "p_preparation_id"
            case schemaVersion = "p_schema_version"
            case mutations = "p_mutations"
        }
    }

    private struct PersonalSyncChangeParameters: Encodable {
        let afterRevision: Int64
        let limit: Int

        enum CodingKeys: String, CodingKey {
            case afterRevision = "p_after_revision"
            case limit = "p_limit"
        }
    }

    private struct CreatedInvitationRow: Decodable {
        let id: UUID
        let token: String
        let expiresAt: Date

        enum CodingKeys: String, CodingKey {
            case id = "invitation_id"
            case token = "invitation_token"
            case expiresAt = "invitation_expires_at"
        }
    }

    private struct InvitationPreviewRow: Decodable {
        let householdName: String
        let role: HouseholdRole
        let expiresAt: Date
        let status: HouseholdInvitationStatus

        var model: HouseholdInvitationPreview {
            HouseholdInvitationPreview(householdName: householdName, role: role, expiresAt: expiresAt, status: status)
        }

        enum CodingKeys: String, CodingKey {
            case householdName = "household_name"
            case role = "invited_role"
            case expiresAt = "invitation_expires_at"
            case status = "invitation_status"
        }
    }

    private struct AcceptedHouseholdRow: Decodable {
        let householdID: UUID
        enum CodingKeys: String, CodingKey { case householdID = "household_id" }
    }
}

enum AccountProviderFactory {
    static func make(bundle: Bundle = .main) -> AdultAuthenticationProvider {
        guard let configuration = SupabaseAccountConfiguration(bundle: bundle) else {
            return UnconfiguredAuthenticationProvider()
        }
        return SupabaseAuthenticationProvider(configuration: configuration)
    }
}
