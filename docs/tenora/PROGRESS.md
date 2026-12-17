# Tenora Family Transition — Progress and Verification

**Last updated:** December 16, 2026
**Current product step:** Build 8 integration and signed-device release gates
**Implementation state:** Steps 01 and 02 are complete. Step 03 has its database
foundation and iOS create, invite, preview, join, and revoke experience. Step 04 now
supports leaving, protected household closure, and consensual ownership transfer without
exposing or deleting personal data. An explicitly separate household-task client now
supports shared creation, assignment, completion, reopening, refresh, soft removal,
detail editing, immutable activity, named task comments, and private per-adult “keep in
front” choices. A separate household-routine
client now supports weekday schedules, assignment, dated completion and reopening,
pause/resume, soft archive, editable details, and complete paginated named completion
history without exposing personal habits.
Personal sync remains disabled, and household realtime/offline sync is not enabled. Step 03 still requires a signed-device, two-adult lifecycle
check before it is closed. Historical-data gates were waived for the initial pre-release
rollout because current development data may be discarded.

## Build 8 integration candidate

The integration branch now contains the complete current personal experience (Today,
Inbox, Saved, Calendar, Habits, ADHD continuity tools, scheduled returns, widgets, and
Shortcuts), optional adult authentication, household lifecycle controls, shared household
tasks and routines, and the development-only private personal-sync validation harness.
No Release build enables private personal sync, and no personal item becomes household
data implicitly.

Automated integration verification covers 253 unit tests and 23 UI tests. The relaunch
test uses an isolated disk-backed test store, proving real persistence across process
launches without reading or modifying the simulator's production data. The final unsigned
Release build result and exact result bundles are recorded in
[RELEASE_CHECKLIST.md](RELEASE_CHECKLIST.md).

Remaining gates require real identities and devices rather than more simulator code:
the two-adult invitation/ownership/privacy lifecycle, same-account two-device sync
adoption and reconciliation, physical-device calendar/reminder/widget/accessibility
checks, and production Supabase operations and disclosures.

## Personal beta readiness — scheduled returns

The local personal capture loop now has an optional collapsed “Bring back” control with
Tomorrow, Next week, and Pick a date. Default title-to-Add capture is unchanged. Returns
are anchored at 9 a.m. in the user's local calendar; Next week means seven calendar days,
and the UI displays the actual date and says it is not a due date. The slice reuses the
existing local `scheduledDate`/`nextSurfaceAt` fields, Today resurfacing, profile-scoped
widget snapshot, and notification opt-in. It adds no schema migration, cloud write,
household sharing, or notification permission request.

The widget retains the existing six-hour calendar freshness and 48-hour ordinary-task/pin
cache limits. Only an explicit scheduled personal return can remain eligible beyond 48
hours, from its promised time through a 24-hour window. The snapshot format and payload
are unchanged, profile-key isolation and replacement invalidation remain in force, and
WidgetKit refresh timing is not presented as an alarm guarantee.

**Verification:** All 155 iOS unit tests pass on iPhone 17 Pro / iOS 26.5, including DST,
date validation, persistence/reload, Today, widget, and unchanged Shortcut coverage. The
targeted Add-button return flow passes, as do the existing default title-only and Keep
today capture flows. The unsigned Release simulator build also passes.

**Remaining personal-beta gates:** Exercise the selected-date transition on a physical
iPhone and Home Screen widget, verify reminders off and on, test VoiceOver and large
Dynamic Type, and complete a real week of personal use. TestFlight/publication and signing
were not initiated by this slice.

**Separate household/cloud gates:** The signed two-adult invitation/revocation and privacy
isolation lifecycle remains pending. Personal scheduled returns neither satisfy nor depend
on that gate, and personal tasks remain structurally separate from household tasks.

## Work completed

### Habit deletion and date navigation — TestFlight build 5

- Added native swipe-left Delete on habit rows with explicit cancel/confirm, plus deletion in the detail toolbar. Habit and history deletion now share one local transaction; widget/reminder updates use the existing publication path.
- Enabled forward date navigation and future week-strip selection; Today returns from either direction. Future check-ins remain disabled, with a store-level guard and planned-day copy.
- Preserved Tenora styling and adapted the date controls for accessibility text sizes.
- Final targeted gate passed 27 unit tests and 4 UI tests on iPhone 17 Pro Max / iOS 26.5. Reviewed and confirmed light/dark and accessibility screenshots. See [HABIT_VERIFICATION.md](HABIT_VERIFICATION.md).
- Signed and uploaded Tenora 1.0.0 build 5 on December 2, 2026. Apple accepted the package and began processing it for TestFlight.

### Siri shortcut registration — TestFlight build 4

- Refreshes the existing task and Saved App Shortcuts when Tenora launches. The reported spoken Siri routing failure remains subject to a device retest.
- Release build and signed archive passed; verified app/extension versions and signatures, App Groups, both discoverable capture intents, four English phrases, and compiled Siri language assets.
- Uploaded Tenora 1.0.0 build 4 to App Store Connect on December 2, 2026. Apple accepted it and began processing for TestFlight.

### Saved — private on-device thought capture

- Added the Saved tab using the existing Tenora theme, with text/link/photo/voice capture, persistent drafts, profile-isolated storage, native sharing, Siri capture, local search, topics, pins, checklists, and optional resurfacing.
- Preserved original media and linked tasks; added independent recurring capture reminders, Recently Deleted, and version-2 backups that retain Saved and continue reading previous exports.
- Kept cloud assistance deferred and all personal-sync production gates off.
- Verified 222 unit tests and 15 UI tests; reviewed light/dark appearance and accessibility-size screenshots. Corrected persisted session-date comparisons exposed by the regression suite without changing the sync protocol.
- Signed and uploaded Tenora 1.0.0 build 3 to App Store Connect for TestFlight on December 2, 2026. Apple accepted the upload and started processing it.

See [SAVED_VERIFICATION.md](SAVED_VERIFICATION.md) for result bundles, release artifacts, and the signed-device TestFlight smoke check.


### Step 04 household task client

- Added a dedicated household-task domain model and service rather than adding a sharing
  flag to personal SwiftData tasks.
- Added an authenticated Supabase client for fetching, creating, completing/reopening,
  and soft-removing household tasks through the previously tested RLS boundary.
- Added optimistic version checks. A stale mutation is rejected and the household list is
  refreshed instead of silently overwriting another adult's update.
- Added a Household Tasks destination that clearly says which household receives the
  task and explicitly states that Today and Inbox tasks remain private.
- Added assignment to active named adults, optional notes, priority, and due dates.
- Added direct completion controls plus leading/trailing swipe actions for completion,
  reopening, and soft removal.
- Added five store tests covering scoped refresh, sign-out clearing, normalized creation,
  server-version replacement, and removal.

**Verification:** The simulator build succeeded and all 145 iOS unit tests passed on the
configured simulator, including all five new household-task tests. Result bundle:
`/tmp/TenoraHouseholdTasksBuild/Logs/Test/Test-Tenora-2026.10.29_16-39-12--0500.xcresult`.
The live database authorization suite for this schema remains 30/30 passing from the
preceding slice. This client slice did not add or alter database objects.

### Step 04 household task details and activity

- Added a household task detail screen for changing title, notes, priority, assignee, and
  due date without changing the task's household identity.
- Explicitly encodes cleared assignees and due dates as `null`, so removing those values
  is persisted instead of being mistaken for an omitted field.
- Added an activity timeline backed by the existing immutable
  `household_task_events` table. Each event shows the active household member's name,
  action, and time.
- Refreshes the activity timeline after detail, assignment, completion, and reopen
  changes while keeping optimistic version checks in place.
- Added focused tests for detail updates and actor-preserving activity retrieval.

**Verification:** The simulator build succeeded and all 147 unit tests passed with zero
failures. Result bundle:
`/tmp/TenoraHouseholdTaskDetailsBuild/Logs/Test/Test-Tenora-2026.10.29_16-49-35--0500.xcresult`.
No migration was required: this slice uses the existing table grants, active-membership
RLS, immutable event writes, and task/event indexes from the authorization foundation.

### Step 04 household task comments

- Added named, timestamped comments to the household task detail screen without mixing
  comments into the task's editable notes.
- Added an append-only `household_task_comments` table. The server derives the author
  from the authenticated Tenora identity, trims the body, and rejects empty comments or
  bodies longer than 2,000 characters.
- Limited reads and writes to active household members. The client cannot spoof an
  author, update a comment, or delete one; comments remain in household history after an
  author leaves while becoming inaccessible to that former member.
- Added database authorization coverage for shared visibility, outsider denial,
  post-departure revocation, retention, grants, and row-level security.
- Added focused store tests for loading comments with task activity and appending the
  server-authored normalized result.

**Verification:** The simulator build succeeded and all 149 unit tests passed with zero
failures. Result bundle:
`/tmp/TenoraCommentsBuild/Logs/Test/Test-Tenora-2026.10.29_16-55-57--0500.xcresult`.
The additive migration was applied to the development project. A rolled-back live
authorization transaction passed all comment checks, including member visibility,
outsider read/write denial, author enforcement, trimming, access revocation after
leaving, and retained history.

### Step 04 private per-member task attention

- Added a separate `household_task_preferences` record instead of placing attention state
  on the shared task. Each adult can keep the same household task in front independently.
- Added a “Kept in Front for Me” section, task-row swipe action, pin indicator, and task
  detail control. The detail screen explicitly says this choice is private.
- The database derives the preference owner from the authenticated Tenora identity.
  Clients cannot select an owner, move a preference to another task, or inspect another
  member's row, including when that member is the household owner or administrator.
- Added a least-privilege `SECURITY INVOKER` command for the race-safe set/clear operation.
  It continues to run as the signed-in adult under the table's RLS and column grants, so
  the mobile client does not need update access to task, household, or owner identity.
- Active membership is required for reads and writes. Leaving immediately removes access
  while leaving the shared task and every other adult's attention state unchanged.
- Added three focused store tests covering scoped loading, local-day expiration, clearing,
  and sign-out cleanup, plus a 27-check database authorization suite.

**Verification:** All 12 focused household-task store tests pass. The complete simulator
suite also passes all 170 tests with zero failures (160 unit and 10 UI). Result bundle:
`/tmp/TenoraAttentionBuild/Logs/Test/Test-Tenora-2026.11.11_16-41-33--0600.xcresult`.
Both additive migrations are applied to the linked development project. A live catalog check
confirmed RLS, the write-guard trigger, all four per-user policies, authenticated
select/delete access, anonymous denial, and column-level grants that let the client change
only the task, household, and expiry fields while preventing client-supplied or updated
`user_id` values. The checked-in 29-assertion rolled-back pgTAP suite remains the repeatable
adversarial gate; the remote SQL confirmation expired before that fixture-writing test was
approved, so it was not represented as a completed live run.
Post-migration advisors report no health findings and no new warning category or count
from this slice. The existing reviewed command-RPC notices, disabled leaked-password
protection notice, and expected unused-index notices on the new empty development schema
remain unchanged.

### Step 04 household routines foundation

- Added a dedicated household-routine model, service, store, and screen instead of adding
  sharing fields to personal habits.
- Added weekday scheduling, optional notes and assignment, dated completion/reopen,
  pause/resume, soft archive, and recent named completion history.
- Kept routine definitions and dated check-ins in separate relational tables. The server
  derives creators, updaters, and completion actors and advances routine versions.
- Limited all routine and completion access to active household members. Anonymous users,
  outsiders, and former members cannot read or mutate either table, and the client cannot
  forge actors or hard-delete routine history.
- Added five focused iOS store tests and a 26-check pgTAP authorization suite covering
  grants, RLS, actor enforcement, normalization, duplicate completion prevention,
  revocation after leaving, history retention, pause/version behavior, and reopening.

**Verification:** The unsigned simulator build succeeded and all 154 iOS unit tests
passed with zero failures. Result bundle:
`/tmp/TenoraCommentsBuild/Logs/Test/Test-Tenora-2026.10.29_17-05-32--0500.xcresult`.
Migration `20261029220413_household_routines_foundation` is applied to the development
project. The live rolled-back pgTAP transaction completed all 26 checks successfully.
Post-migration advisors found no new security warnings or missing-index findings from
this slice.

### Step 04 household routine details and editing

- Made every household routine row open a detail screen where active members can edit the
  title, notes, weekday schedule, and assignee.
- Added complete, deterministic pagination for a routine's dated completion history,
  including the completing member and both the occurrence date and check-off time.
- Kept pause/resume and today's completion/reopen controls available from the detail
  screen while continuing to label personal habits as private and separate.
- Extended optimistic version handling so a stale edit is rejected, the latest server
  routine is refreshed, and another adult's changes are not silently overwritten.
- Added only field-level update grants for `title`, `notes`, `weekdays`, and `assigned_to`.
  Household identity, creator, updater, version, timestamps, and archive state remain
  inaccessible through the detail-edit payload and are enforced by the existing trigger.

**Verification:** The simulator build succeeded and all 157 iOS unit tests passed with
zero failures. Result bundle:
`/tmp/TenoraCommentsBuild/Logs/Test/Test-Tenora-2026.10.29_17-23-00--0500.xcresult`.
Migration `20261029221900_household_routine_editing` is applied to the development
project. The live rolled-back pgTAP transaction completed all 20 editing authorization
checks successfully. The post-migration advisor results are unchanged: no new security
or performance findings were introduced.

### Product backlog additions

- Added an unscheduled low-friction text-capture concept: users can eventually text
  Tenora and receive the capture in their private Inbox without opening the app.
- Added an unscheduled companion web interface for capture, review, planning, and
  household coordination.
- Both concepts are explicitly gated behind private sync, production authentication, and
  household authorization. Neither changes the current Step 03–05 delivery order, and
  neither permits personal content to become household-visible by default.

### Step 03 household identity foundation

- Reconciled the repository roadmap to the approved five product steps.
- Designed shared household identity as a separate boundary from all personal tasks,
  habits, schedules, settings, calendar information, and attention state.
- Added a migration for households, adult memberships, server-managed invitation state,
  and immutable security audit events.
- Household creation derives the creator from the authenticated Tenora identity and
  atomically provisions an owner membership.
- Added indexed ownership and membership constraints, including one active household per
  adult for this release.
- Added RLS boundaries so members can read only their household, managers can read only
  their household's invitation state, and unrelated adults cannot observe any of it.
- Direct client writes to memberships, invitations, and audit events are denied; those
  lifecycle changes are reserved for controlled command functions in the next slice.
- Added a transactional pgTAP authorization test covering household provisioning,
  isolation, grants, RLS, and audit behavior.
- Added guarded invitation commands for create, privacy-safe preview, atomic acceptance,
  and revocation. Raw 256-bit invitation tokens are returned only once and only hashes are
  stored.
- Enforced a maximum 30-day invitation lifetime, a 20-pending-invitation household limit,
  owner-only admin invitations, one active household per adult, single-use acceptance,
  and idempotent revocation.
- Added a 27-assertion pgTAP invitation suite covering execution grants, hashing,
  normalization, preview, acceptance, isolation, replay rejection, revocation, and audit
  behavior.
- Added the iOS Household settings experience for creating a household, showing adult
  members, creating and sharing one-time invitations, joining by pasted code or link, and
  revoking pending invitations.
- Added `tenora://household/invite/<token>` deep-link routing. A link opened while signed
  out is retained until the adult signs in, then previewed without exposing household
  details to an anonymous session.
- Kept the main Settings menu concise while moving privacy guidance and invitation details
  into the Household screen.
- Reused the authenticated Supabase session for household requests; the iOS app contains
  only the publishable client key and calls the guarded server commands already covered by
  the database authorization tests.

**Verification:** All three Step 03 foundation migrations are recorded in the linked
development project. Transactional live checks proved owner provisioning and rename
auditing, zero-row visibility for an unrelated authenticated adult, no anonymous household
read access, no client INSERT privilege for memberships/invitations/audit events, and no
client access to the private helper schema. RLS is enabled on all four new tables. The
performance advisor's missing foreign-key index was corrected; only expected unused-index
notices remain before real traffic. The security advisor still reports leaked-password
protection disabled; the current Apple-only authentication path does not accept passwords,
but the setting must be enabled before any password-based provider is offered.

The checked-in pgTAP file covers the same boundary. The remote SQL transport parses an
entire batch before executing its in-transaction `create extension`, so it could not run
that file as a single request without permanently enabling pgTAP. Equivalent transactional
checks ran successfully instead; the pgTAP file remains the repeatable CLI/CI gate. No iOS
source changed in this database-only slice, so the previously passing 126-unit/10-UI app
baseline remains the current client verification.

Invitation verification used three temporary authenticated adults in a rolled-back live
transaction. The owner created a 64-character token; the invitee previewed and accepted it,
received an `adult` membership, and saw both household members; the unrelated adult saw
zero household, membership, invitation, and audit rows. A second acceptance failed with
SQLSTATE `55000`, and revocation produced a visible `revoked` state while a repeated revoke
returned false. Supabase's security advisor intentionally reports four
`authenticated_security_definer_function_executable` warnings for these four public RPCs.
This is a reviewed exception: each RPC is deliberately callable only by `authenticated`,
rejects anonymous-auth sessions, derives the actor from `auth.uid()`, performs its own
current database membership check, uses an empty `search_path`, exposes no service secret,
and is the controlled transaction boundary. The pre-existing Apple-only password-protection
warning also remains; performance findings are expected unused indexes before traffic.

The iOS household build passes with the pinned Supabase client. All 133 unit tests pass on
iPhone 16 Pro / iOS 18.3.1, including six household-store tests and household deep-link
coverage. The focused Settings UI test also passes and confirms the Household destination
is present without adding explanatory paragraphs to the root menu. Result bundles:
`/tmp/TenoraHouseholdBuild/Logs/Test/Test-Tenora-2026.10.27_12-58-16--0500.xcresult`
and `/tmp/TenoraHouseholdBuild/Logs/Test/Test-Tenora-2026.10.27_12-58-43--0500.xcresult`.

**Remaining Step 03 gate:** On two signed devices or two separate Apple test accounts,
create a household as the first adult, share the generated invitation, open it as the
second adult, join, confirm both adults appear, revoke a second unused invitation, and
confirm both adults' personal tasks, habits, schedules, calendar details, focus state, and
settings remain absent from the other account. Only after this passes should Step 04 begin
granting or testing access to shared productivity records.

### Step 04 household permissions — leaving a household

- Added an authenticated `leave_household()` command that derives the adult from the
  active session, locks the current membership, and accepts no user or household ID from
  the client.
- Adults and administrators can leave. Their membership is retained as `left`, its end
  time is recorded, and an immutable `member_left` audit event preserves household
  history.
- Leaving immediately removes access to household records while preserving the household,
  remaining memberships, and all private local tasks, habits, schedules, calendar details,
  attention state, and settings.
- Owners cannot leave yet. The database and app require ownership transfer first so one
  adult cannot erase or strand the shared household for everyone else.
- Added a destructive confirmation flow in Household settings and clear owner guidance.
  The app clears the departed household and invitation state after the command succeeds.
- Added a 13-assertion transactional pgTAP suite covering grants, owner protection,
  immediate access removal, idempotency, retained history, and unrelated-adult behavior.

**Verification:** Migration `20261029200942_leave_household_command` is applied to the
linked development project. All 13 database assertions passed in a rolled-back live
transaction. The complete iOS unit suite passed on iPhone 16 Pro / iOS 18.3.1 with 135
tests and zero failures; the focused household store suite passed all eight tests. Result
bundle: `/tmp/TenoraLeaveHouseholdDerivedData/Logs/Test/Test-Tenora-2026.10.29_15-11-38--0500.xcresult`.

Supabase's security advisor now reports the expected reviewed warning for this public
security-definer command, alongside the four invitation commands. It is intentionally
authenticated-only, rejects anonymous sessions, derives the actor from `auth.uid()`,
checks current membership in the database, accepts no identity parameters, and uses an
empty `search_path`.

### Step 04 household permissions — ownership transfer

- Added household-visible preferred names and now require a name when creating a household
  or accepting an invitation. Existing unnamed adults receive an in-app name prompt.
- Added a consensual single-owner transfer workflow. The current owner can request one
  active named adult or admin; the recipient must accept within seven days, after which the
  former owner remains as an adult member.
- Added owner cancellation, recipient decline, lazy expiration during household refresh,
  friendly stale-action handling, and in-app pending-request alerts.
- Enforced one active owner, one pending request, first-committed concurrency behavior,
  participant-only pending visibility, household-local name uniqueness, and immutable audit
  events for every transfer transition.
- Updated the invitation, leave, closure, and household-foundation database tests for the
  required-name contract and added a 30-assertion ownership-transfer suite.

**Verification:** Migrations `20261029205609_household_ownership_transfer` and
`20261029210738_merge_account_profile_read_policies` are applied to the linked development
project. The five transactional database suites pass, including all 30 ownership
assertions for authorization, visibility, single-owner enforcement, acceptance,
cancellation, decline, expiry, and audit history. The simulator app build succeeds. The
focused household store suite passes all 13 tests, and the complete iOS unit suite passes
all 140 tests on iPhone 17 Pro Max / iOS 26.5. Result bundle:
`/tmp/TenoraOwnershipBuild/Logs/Test/Test-Tenora-2026.10.29_16-01-46--0500.xcresult`.

The post-migration database review reports no missing RLS policies or overlapping
permissive policies. Its remaining security-definer notices describe the intentionally
authenticated command boundary, and its unused-index notices are informational for the
new, nearly empty development tables. Leaked-password protection remains a Supabase
project setting to enable before email/password authentication is offered; Tenora's
current adult sign-in uses Apple.

Server-driven APNs delivery for transfer requests remains deferred until Tenora has remote
push infrastructure; the request is surfaced whenever either participant opens Household.

### Step 04 household permissions — shared-task authorization foundation

- Added a dedicated `household_tasks` record type. Existing personal SwiftData tasks are
  unchanged, remain local-only, and are never inferred to be household-visible.
- Added immutable `household_task_events` history with database-recorded creator, updater,
  completion actor, timestamps, and monotonically increasing task versions.
- Added active-membership RLS for task and history reads and writes, with explicit Data API
  grants. Anonymous callers, unrelated households, and former members receive no access.
- Prevented clients from changing a task's household, hard-deleting records, forging
  history, assigning a task to a non-member, or writing trusted actor/version fields.
- Added covering indexes for the household, assignment, actor, retention, and timeline
  access paths identified by the database advisor.
- Added a 30-assertion adversarial suite covering member collaboration, cross-household
  isolation, revocation, assignment validation, audit retention, actor attribution, and
  rejected-write atomicity.

**Verification:** Migrations `20261029211713_household_task_authorization_foundation` and
`20261029211916_index_household_task_relations` are applied to the linked development
project. All six household database suites pass in rolled-back live transactions: 142
assertions total, including all 30 shared-task authorization checks. The post-migration
security review reports no missing RLS or newly exposed privileged functions. The
performance review reports no unindexed foreign keys; remaining unused-index notices are
expected for new development tables without production traffic.

**Release boundary:** This slice intentionally adds no shared-task screen and no upload
path for personal tasks. The next implementation piece can build the client repository and
explicit household-task UI on top of this verified boundary after the signed-device
membership gate is completed.

### Step 04 household permissions — closing a household

- Added a protected owner-only closure workflow. Closure is allowed only when the owner
  is the household's sole remaining active adult, preventing one person from removing
  another adult's access to future shared household information.
- The iOS confirmation requires the owner to type the exact household name. When other
  adults remain, the close action is disabled and explains that they must leave first.
- Closure revokes every unused invitation, ends the owner's active membership, and marks
  the household closed with its actor and timestamp. It never deletes the household,
  membership records, invitation history, audit events, or anyone's private Tenora data.
- Ended memberships no longer count toward the one-active-household limit, so former
  members can create or join a new household.
- Added a database trigger that prevents any command or concurrent invitation acceptance
  from activating a membership after closure.
- Added a 20-assertion transactional pgTAP suite covering execution grants, owner-only
  authorization, active-member protection, invitation revocation, immediate access
  removal, idempotency, retained history, and unrelated-adult behavior.

**Verification:** Migrations `20261029201936_close_household_command` and
`20261029202057_prevent_closed_household_reactivation` are applied to the linked
development project. All 20 database assertions passed in a rolled-back live
transaction. The complete iOS unit suite passed on iPhone 16 Pro / iOS 18.3.1 with 136
tests and zero failures; the focused household store suite passed all nine tests. Result
bundle: `/tmp/TenoraCloseHouseholdDerivedData/Logs/Test/Test-Tenora-2026.10.29_15-20-05--0500.xcresult`.

The security advisor reports the expected reviewed authenticated security-definer warning
for `close_household()`. The command is intentionally authenticated-only, accepts no user
or household IDs, derives the actor from `auth.uid()`, locks the current membership and
household, verifies the caller is the sole active owner, and uses an empty `search_path`.
The advisor's other warnings are unchanged. Performance findings remain expected unused
indexes before production traffic.

### Phase 4 local-only sync foundation

- Added additive `TenoraSchemaV2` with a generic sync-metadata sidecar; V1 content models remain unchanged.
- Added idempotent startup inventory for tasks, habits, completions, retained player progress, and retained game unlocks.
- Backfilled records as personal, local-only, owned by the active local profile, with no cloud owner or household assignment.
- Local task and habit repositories now maintain metadata for changes and deletion tombstones in SwiftData.
- Added content-free inventory reporting, explicit optimistic-concurrency/deletion conflict rules, and separate disabled read/write feature gates.
- Added focused tests for private defaults, idempotent backfill, tombstones, conflict behavior, and legacy-store opening.
- Replaced the production file outbox with a SwiftData mutation journal that commits in the
  same save as task/habit content and metadata.
- Added stable idempotency keys, base-version fields, bounded retry scheduling, blocked
  conflict state, and content-free failure codes.
- Added retry-safe, idempotent import of pending Phase 2 file mutations into the journal.
- Removed the protocol fallback that allowed a separate file queue to masquerade as
  transactional staging. Nontransactional staging now fails closed.
- Task and habit repositories roll back pending SwiftData changes when mutation staging
  or the final save fails, preventing later saves from committing orphaned content or
  metadata.
- Added persistent restart coverage proving content, idempotency keys, retry state,
  attempt timing, and content-free failure codes recover together.
- Added a mandatory local preparation service for future uploads. It atomically saves and
  reopens a complete profile-scoped backup before writing a separate reconciliation report.
- The visible report compares content, metadata, tombstones, transitions, and journal
  entries using counts plus stable SHA-256 fingerprints; it never stores raw record IDs,
  profile IDs, titles, notes, habit names, calendar content, or mutation payloads.
- Missing metadata, live orphan metadata, profile/scope mismatches, invalid bookkeeping,
  and duplicate IDs block readiness while leaving the safety backup intact.
- Data & Privacy can create or refresh the report. Restore invalidates it and local-data
  deletion removes both safety artifacts.
- This local-only slice added no Supabase productivity schema or upload code; the separate
  server-foundation slice below was added later while the client gates remained off.

### Phase 4 private personal-sync server foundation

- Added separate current-state, cursor-log, and mutation-receipt tables for personal tasks,
  habits, habit completions, retained player progress, and retained game unlocks.
- Enabled RLS on all three tables and removed all anonymous/authenticated raw-table and
  sequence grants. RPCs derive the owner from the authenticated Tenora identity; callers
  cannot submit an owner or household ID.
- Added a bounded transactional batch command: 100 mutations and 5 MiB per batch, 512 KiB
  per payload, stable advisory-lock ordering, optimistic versions, deletion tombstones,
  immutable completion deduplication, and applied/conflict/rejected acknowledgements.
- Added durable mutation receipts. Exact retries return the original acknowledgement
  without another record/change write; mutation-ID reuse with different input is rejected.
- Added cursor download and content-free inventory RPCs. The inventory exposes counts and
  a deterministic SHA-256 fingerprint but no IDs or content. Cursor downloads join against
  current state so an old log entry cannot return payload content after deletion.
- Added a 45-assertion rolled-back pgTAP suite covering RLS, grants, anonymous denial,
  owner derivation, cross-account isolation, retry deduplication, key-reuse rejection,
  stale-version conflicts, updates, tombstones, pagination, malformed batches, and
  content-free inventory behavior.
- Applied migrations `20261112223301_personal_sync_server_foundation` and
  `20261112223418_fix_personal_sync_record_lock_key` to the linked development project.
  The corrective migration records the operator-precedence defect found by the first live
  test run; the complete suite then passed.
- Re-ran Supabase security, performance, and health advisors. Health has no findings. The
  three new authenticated `SECURITY DEFINER` warnings are intentional reviewed command
  boundaries; the app has no raw-table grants, every command checks the derived identity,
  and every definition uses an empty search path. The one new unused-index notice is
  expected before production traffic.
- The remote Supabase database linter completed at warning level without an execution
  error, and the test transaction rolled back cleanly with zero personal records, changes,
  or receipts retained.
- Kept both iOS sync gates off. No app transport, upload, download, or source-of-truth
  change was introduced by this server slice.

**Verification:** The focused repository suite passed all 14 tests and the focused sync
foundation/preparation suite passed all seven tests. The complete simulator run passed all
175 tests (165 unit and 10 UI), with zero failures, including an explicit V1-to-V2 store
migration, retry-safe legacy-queue import, transactional rollback, persistent restart
recovery, stable content-free fingerprints, anomaly blocking, and safety-artifact deletion.
Result bundle:
`/tmp/TenoraJournalBuild/Logs/Test/Test-Tenora-2026.11.12_12-28-00--0600.xcresult`.

### Phase 4 starting-copy decision and disabled iOS transport

- Added typed iOS request/response contracts for the content-free inventory, bounded
  mutation batch, durable acknowledgements, and cursor change page.
- Connected those contracts to the authenticated Supabase provider without exposing the
  provider or enabling any call path.
- Added an explicit bootstrap planner for device-only, seed-this-device, and
  use-existing-cloud decisions. Seeding requires an empty cloud inventory; choosing cloud
  requires a nonempty inventory. Automatic merge and silent overwrite are unavailable.
- Bound cloud choices to the local profile, authenticated account, preparation ID, backup
  digest, server fingerprint, and server high-water revision so changed evidence invalidates
  the decision.
- Persisted the choice in a profile-namespaced repository. Refreshing safety evidence,
  restoring a backup, and deleting local data clear the saved choice.
- Added the concise Data & Privacy choice flow behind a new disabled setup gate. The
  existing read and write gates also remain false, so no data can upload or download.
- Added tests for profile isolation, missing evidence, unsafe starting-copy rejection,
  evidence invalidation, JSON transport compatibility, and all three disabled gates.

**Verification:** The focused `PersonalSyncFoundationTests` suite passed all 14 tests, and
the complete unit-test target passed all 172 tests on iPhone 16 Pro / iOS 18.3.1 with zero
failures. Full-unit result bundle:
`/tmp/TenoraBootstrapBuild/Logs/Test/Test-Tenora-2026.11.13_10-14-04--0600.xcresult`.
The simulator app container still emits the previously documented frozen-V1 `Array<String>`
materialization warning and an unknown-model startup recovery warning; the isolated test
stores and assertions pass.

### Phase 4 acknowledgement, cursor, and fake reconciliation foundation

- Added a profile/account-bound, content-free inbound cursor in a dedicated UserDefaults
  namespace. Corrupt, mismatched, invalid, and regressing cursor state fails closed.
- Added strict local mutation encoding that rejects unsupported entities, malformed IDs,
  negative versions, non-object upserts, delete payloads, and oversized payloads before a
  network request.
- Added an atomic local acknowledgement applier. It validates the batch/preparation/schema,
  exact mutation-ID set, record identities, and status fields before changing any local
  state. Applied mutations are removed and metadata receives its cloud owner/version;
  conflicts and rejections stay blocked with content-free failure codes.
- Added an injected reconciliation coordinator for bounded uploads, transport retry
  scheduling, inbound-page validation, idempotent inbound application, and post-apply
  cursor advancement. Malformed server replies leave the whole batch untouched, and an
  inbound application failure leaves the cursor unchanged.
- Production does not construct or schedule the coordinator. Setup, cloud-read, and
  cloud-write gates remain hard-disabled, so this slice made no user-data network call and
  changed no source of truth.
- First-copy snapshot generation and the real SwiftData inbound content applier remain the
  next implementation boundary before interruption and convergence testing.

**Verification:** The focused `PersonalSyncFoundationTests` suite passed all 21 tests on
iPhone 17 Pro Max / iOS 26.5. The complete iOS unit target passed all 179 tests with zero
failures or skips. The simulator app build also succeeded. Full-unit result bundle:
`/tmp/TenoraPhase4ReconciliationFullTests/Logs/Test/Test-Tenora-2026.11.13_14-23-58--0600.xcresult`.

### Phase 4 canonical first copy and transactional inbound application

- Added a first-copy stager that covers tasks, habits, habit completions, retained player
  progress, retained unlocks, and deletion tombstones. It replaces superseded sync-record
  journal entries with the current verified local truth while preserving unrelated
  transition-plan work.
- First-copy mutation IDs are derived deterministically from the preparation, entity,
  record, and operation. Re-staging the same preparation reuses the exact idempotency keys.
  Every seed mutation requires server version zero and remains durable in SwiftData.
- Added real inbound SwiftData application for all five sync entities. A page commits in
  one transaction, repeated server versions verify the already-applied local state, stale
  versions cannot roll state backward, and server deletes retain synchronized metadata
  tombstones.
- Inbound application refuses to overwrite a pending mutation, local-only content,
  wrong-account metadata, malformed identity, or a changed immutable completion/unlock.
  A failure leaves the whole page untouched so the separate cursor cannot advance.
- Retained player-progress updates now participate in the same transactional mutation
  journal as task and habit updates. This does not restore the retired gamified UI.
- Production still does not construct or schedule the coordinator. Setup, read, and write
  gates remain hard-disabled.

**Verification:** The focused `PersonalSyncFoundationTests` suite passed all 27 tests on
iPhone 17 Pro Max / iOS 26.5. The complete unit target passed all 185 tests with zero
failures or skips. The unsigned iOS device build also passed. Full-unit result bundle:
`/tmp/TenoraNextPhaseFinalComplete/Logs/Test/Test-Tenora-2026.11.16_13-27-30--0600.xcresult`.

### Phase 4 durable first-upload session

- Added a content-free, profile/account-bound bootstrap session with monotonic phases for
  upload, final download, blocked recovery, and completion. It persists the opaque IDs of
  the exact canonical first-copy mutations, not record IDs or user content.
- A first upload now resumes safely over multiple 100-mutation batches even after the
  server becomes nonempty. The original empty-cloud inventory remains evidence for that
  one session instead of being incorrectly re-evaluated after batch one.
- Reconciliation derives confirmed and blocked progress from the transactional SwiftData
  journal after every acknowledgement. This recovers safely if the app stops between a
  local acknowledgement commit and the separate session-progress save.
- Bootstrap batches exclude transition-plan work and sync edits created after the staged
  snapshot. Those entries remain queued for the future ongoing-sync compaction flow.
- The session becomes complete only after uploads are confirmed and a final valid cursor
  page has been applied and saved. Production still does not construct or schedule this
  flow; all setup, read, and write gates remain hard-disabled.

**Verification:** The focused `PersonalSyncFoundationTests` suite passed all 30 tests on
iPhone 17 Pro Max / iOS 26.5. The complete unit target passed all 188 tests with zero
failures or skips. The unsigned iOS device build also passed. Full-unit result bundle:
`/tmp/TenoraBootstrapDevice/Logs/Test/Test-Tenora-2026.11.16_16-28-14--0600.xcresult`.

### Phase 4 backup-gated existing-cloud replacement

- Added a separate explicit confirmation boundary for choosing an existing cloud copy.
  Confirmation is profile/account/evidence-bound, expires after 15 minutes, and verifies
  the exact saved safety-backup bytes before replacement may begin.
- The client rechecks the selected server inventory, downloads the complete cloud change
  history, collapses repeated history into current records, and independently reproduces
  the server's counts, tombstones, per-entity counts, high-water revision, and fingerprint.
- Every cloud payload is decoded and applied in an isolated in-memory SwiftData store
  before live content is touched. One live transaction replaces only the five personal
  sync families, metadata, and supported sync mutations. Preferences and transition-plan
  work remain untouched, and the verified local backup remains available.
- Added content-free confirmed/applying/local-applied/complete recovery phases. The
  applying checkpoint is durable before the transaction, so restart can safely recognize
  an already committed replacement. Changed local or cloud evidence stops for a fresh
  decision rather than merging.
- Cursor state is saved only after the live transaction. Production still does not
  construct this flow, and all setup/read/write gates remain hard-disabled.

**Verification:** The focused `PersonalSyncFoundationTests` suite passes all 34 tests on
iPhone 17 Pro Max / iOS 26.5, including confirmation, tampered-backup, changed-cloud,
transition-journal preservation, and interrupted-checkpoint recovery cases. The complete
unit target passes all 192 tests with zero failures or skips. The unsigned iOS device
build also passes. Full-unit result bundle:
`/tmp/TenoraCloudReplacementFullTests/Logs/Test/Test-Tenora-2026.11.16_16-47-31--0600.xcresult`.

### Phase 4 ordered post-sync edit compaction

- Synchronized records now stage mutations against their current acknowledged server
  version. Repeated edits compact to the latest payload only while the older envelope is
  provably unsent.
- Before transport, the coordinator durably claims exact journal entries and selects at
  most the oldest ready mutation for each record. A mutation in flight, blocked, or waiting
  for backoff prevents a successor from jumping ahead.
- Editing during an upload creates a successor rather than changing bytes already sent
  under an idempotency key. An applied acknowledgement advances metadata, removes the
  predecessor, and rebases that successor to the returned server version in one save.
- Restart recovers abandoned claims without changing mutation IDs. Conflicts, rejections,
  and edits queued behind an acknowledged deletion block the remaining record chain with
  content-free reasons.
- Canonical base-zero first-copy IDs remain protected, and normal post-bootstrap work can
  begin only after the bootstrap session is complete. All production gates remain off.

**Verification:** The focused `PersonalSyncFoundationTests` suite passes all 40 tests on
iPhone 17 Pro Max / iOS 26.5, including unsent compaction, in-flight successor handling,
ordered retry, acknowledgement rebasing, abandoned-claim recovery, inbound predecessor
echo, and delete/edit conflict cases. The complete unit target passes all 198 tests with
zero failures or skips, and the unsigned iOS device build passes. Full-unit result bundle:
`/tmp/TenoraCompactionTests/Logs/Test/Test-Tenora-2026.11.16_17-05-44--0600.xcresult`.

### Phase 4 interruption and two-device proof matrix

- Added a deterministic stateful server harness that preserves mutation receipts,
  server versions, revisions, tombstones, and cursor pages across multiple simulated
  clients.
- Proved the ambiguous-commit case: when the server applies a batch but its response is
  lost, Tenora schedules a retry with the same mutation ID; the server returns its durable
  receipt and produces only one change.
- Proved two-device convergence after independent offline work. Both clients finish with
  identical tasks and habits, empty outboxes, and revision 3 cursors.
- Centralized sync checkpoint invalidation. Successful backup restore and local reset now
  clear the profile's starting-copy choice, upload session, replacement session, and
  cursor. Restored content is re-inventoried as local-only with no cloud owner/version.
- Proved account/profile checkpoint isolation: invalidating one local profile neither
  exposes nor clears another profile's cursor.
- No production coordinator, scheduler, or feature gate changed.

**Verification:** The focused `PersonalSyncFoundationTests` suite passes all 44 tests on
iPhone 17 Pro Max / iOS 26.5. The complete unit target passes all 202 tests with zero
failures or skips. Focused result bundle:
`/tmp/TenoraProofMatrixFocused/Logs/Test/Test-Tenora-2026.11.19_16-58-50--0600.xcresult`.
Full-unit result bundle:
`/tmp/TenoraProofMatrixFull/Logs/Test/Test-Tenora-2026.11.19_17-01-04--0600.xcresult`.

### Phase 4 development-only personal-sync lifecycle

- Kept `personalSyncSetupEnabled`, `personalSyncReadEnabled`, and
  `personalSyncWriteEnabled` hard-disabled for production.
- Added a second, compile-time-safe development boundary: the lifecycle can execute only
  in a Debug build launched with `-enable-development-personal-sync`. A normal Debug
  launch and every Release build remain inert.
- Wired foreground activation, account changes, and a manual Sync now action to the proven
  coordinator behind that boundary.
- Reopened and verified the exact safety backup, refreshed cloud inventory, and revalidated
  the account/evidence-bound starting-copy choice immediately before first upload.
- Added bounded reconciliation, durable retry/conflict reporting, and task/habit reloads
  after inbound application.
- Added privacy-safe status and recovery UI that shows only counts, checkpoints, retry
  times, completion times, and non-content failure categories.
- Kept existing-cloud replacement behind its separate confirmation workflow; it is never
  selected or performed automatically by this lifecycle.
- Added tests proving inert default behavior, content-free setup states, durable retry
  display, and a complete development upload/cursor lifecycle through injected transport.

**Verification:** The focused `PersonalSyncFoundationTests` suite passes all 48 tests on
iPhone 17 Pro Max / iOS 26.5. The complete unit target passes all 206 tests with zero
failures or skips. The unsigned generic-device Release build passes, proving the Debug
opt-in does not create a Release activation path. Focused result bundle:
`/tmp/TenoraLifecycleBuild/Logs/Test/Test-Tenora-2026.11.24_12-07-08--0600.xcresult`.
Full-unit result bundle:
`/tmp/TenoraLifecycleBuild/Logs/Test/Test-Tenora-2026.11.24_12-09-49--0600.xcresult`.

### Phase 4 separately confirmed second-device cloud adoption

- Connected the already proven cloud-replacement engine only to a separate destructive
  confirmation in the explicitly opted-in Debug Data & Privacy screen.
- Kept starting-copy selection non-destructive. Automatic foreground/account-change sync
  returns without reading or replacing cloud content until the confirmation is given.
- Revalidates the safety backup, account, evidence-bound choice, and cloud inventory before
  replacing the five personal record families. Settings, calendar access, and transition
  work remain local.
- Preserves the crash-recovery checkpoint and exposes a content-free stopped state instead
  of retrying destructive work invisibly.
- Treats a completed replacement checkpoint as durable second-device starting-copy proof,
  allowing later foreground reconciliation to continue from its saved cursor.
- Corrected first-device continuation so its completed upload session remains authoritative
  after the once-empty cloud becomes nonempty.
- Allowed sub-millisecond timestamp variance caused by JSON millisecond serialization while
  retaining monotonic count, revision, phase, and material timestamp-regression checks.
- Reviewed the December 8 Supabase changelog. The repository remains pinned to stable
  Supabase Swift 2.55.4; the new v3 API is public alpha and is not adopted in this slice.

**Verification:** The focused `PersonalSyncFoundationTests` suite passes all 50 tests on
iPhone 17 Pro Max / iOS 26.5. It proves no automatic replacement, explicit backup-gated
replacement, incremental sync after replacement, and repeated first-device sync without a
false setup reset. The complete unit target passes all 208 tests with zero failures or
skips. The unsigned generic-device Release build passes, confirming the development-only
activation boundary remains compiled off. Focused result bundle:
`/tmp/TenoraCloudReplacementBuild/Logs/Test/Test-Tenora-2026.12.08_13-12-55--0600.xcresult`.
Full-unit result bundle:
`/tmp/TenoraCloudReplacementBuild/Logs/Test/Test-Tenora-2026.12.08_13-15-00--0600.xcresult`.

**Development service read-only check:** The three raw personal-sync tables still have RLS
enabled and expose no select/insert/update/delete privileges to either `anon` or
`authenticated`. The three public RPCs remain unavailable to `anon` and intentionally
executable by `authenticated`; each is `SECURITY DEFINER` with an empty search path and an
explicit session-derived Tenora-user check. Health advisors report no findings. Security
advisors flag the intentionally authenticated command RPCs and disabled leaked-password
protection; no schema or project setting was changed in this slice. The authenticated
signed-device RPC behavior remains part of the manual matrix.

### Phase 3 optional-account foundation

- Added a normal-app adult account state machine independent from the disabled Agent Bridge.
- Added native Sign in with Apple with a cryptographic nonce and pinned Supabase Swift 2.55.4.
- Uses the supported Supabase Apple default Keychain session store; no service credential is embedded.
- Added explicit, two-step local-profile association with interruption recovery and reverse uniqueness.
- Added a privacy gate for incomplete and cross-profile account transitions, with widget blanking before profile activation.
- Added concise Account settings and clear local-only/no-upload language.
- Added and applied additive Supabase identity migrations with stable Tenora UUIDs, provider mappings, minimal account profiles, RLS, grants, and private trigger-based provisioning.
- Added local account lifecycle tests and a database authorization test file.
- Documented setup, lifecycle, recovery, rollback, and deferred cloud work in `ACCOUNT_LIFECYCLE.md`.

**Disposition:** COMPLETE for the Phase 3 development-foundation scope. The development
Supabase environment, client configuration, migrations, RLS checks, advisor checks, and
signed-device Sign in with Apple lifecycle are verified. No productivity data is uploaded.
Staging, production operations, deletion/export, and public-release disclosures remain
release gates rather than blockers to closing this implementation phase.

### Phase 3 verification

- Unsigned generic-device Debug build with Supabase Swift 2.55.4: passed.
- Unit suite on iPhone 16 Pro / iOS 18.3.1: 117 executed, 117 passed, 0 failed or skipped.
- UI regression suite on iPhone 16 Pro / iOS 18.3.1: 10 executed, 10 passed, 0 failed or skipped.
- Combined current iOS coverage: 127 tests.
- Post-live-migration full suite on iPhone 16 Pro / iOS 18.3.1: 127 executed, 127 passed, 0 failed or skipped.
- Post-live-migration result bundle: `/tmp/TenoraPhase3LiveGateDerivedData/Logs/Test/Test-Tenora-2026.10.22_13-45-06--0500.xcresult`.
- Unit result bundle: `/tmp/TenoraAuthTestsVerified/Logs/Test/Test-Tenora-2026.10.21_14-48-43--0500.xcresult`.
- UI result bundle: `/tmp/TenoraAuthUITestsFinal/Logs/Test/Test-Tenora-2026.10.21_14-43-24--0500.xcresult`.
- `git diff --check`: passed.
- Supabase development project `hcwtsntljmpbkgzclnxs` is linked and both identity migrations are recorded remotely.
- Live schema verification confirmed RLS on all three account tables, four authenticated ownership policies, no anonymous identity-table access, and no app-role execution privilege on the private provisioning function.
- The transactional pgTAP authorization file completed against the linked database through the Docker-free SQL runner. The CLI's dedicated `test db --linked` wrapper could not run because it unnecessarily required a local Docker/Podman executable on this machine.
- Post-migration advisors report no security warnings. The only performance notice is that the newly created foreign-key index is unused before production traffic, which is expected.
- Signed-device gate reported complete by the product owner on October 22, 2026: Apple sign-in succeeded, the current local profile was connected, the session survived force-quit/relaunch, sign-out succeeded, and local tasks, habits, and settings remained intact.
- Live database verification after the device sign-in confirmed exactly one Apple identity, one Supabase Auth user, one Tenora user, one identity mapping, and one account profile.

- Audited SwiftUI startup, dependency ownership, tabs, navigation, sheets, and deep links.
- Audited all SwiftData entities and other local persistence locations.
- Audited task, habit, legacy gamification, ADHD support, widgets, App Intents, notifications, and EventKit integration.
- Audited Agent Bridge iOS client, OAuth/Keychain flow, Express service, PostgreSQL RLS migration, MCP tools, deployment files, and backend tests.
- Audited assets, privacy manifests, entitlements, XcodeGen configuration, tests, dependencies, and CI.
- Classified features as implemented, partial, or missing.
- Designed the target household privacy boundary and backend approach.
- Designed a staged, rollback-capable migration that preserves local records, settings, and legacy game data.
- Created the five planning documents under `docs/tenora/`.
- Froze the existing five-model SwiftData graph as `TenoraSchemaV1` behind an explicit `TenoraMigrationPlan` and one container factory.
- Added a versioned, checksummed backup containing tasks, habits, completions, preserved player progress/unlocks, transitions, focus/recovery state, working schedule, and attention/calendar/reminder preferences.
- Added restore with checksum and relationship validation, isolated-store staging, a pre-restore recovery copy, and transaction-scoped replacement.
- Added compatibility decoding for the previous incomplete JSON export.
- Replaced ordinary persistent-store startup failure with a non-destructive recovery screen and temporary store; the original store is not deleted.
- Prevented the practical habit tracker from overwriting preserved XP, level, and unlock-era progress values.
- Repaired the calendar settings UI test with a stable accessibility identifier.
- Added regression tests for full backup/restore, altered-file rejection, orphan-record rejection without live-data mutation, unversioned-store reopening, and legacy game-progress preservation.
- Added repository protocols and concrete local repositories for habits, completions, retained progress, transitions, settings, profiles, and a mutation outbox.
- Removed SwiftData knowledge from `HabitStore`; presentation stores now depend on domain repository contracts.
- Added profile-specific SwiftData locations while preserving the original offline store URL.
- Moved active settings UI and calendar/reminder behavior to a versioned, profile-scoped settings repository with compatibility reads for existing keys.
- Namespaced task/habit widget snapshots and pending habit actions by active profile.
- Added a durable, profile-separated JSON mutation outbox without enabling any upload or cloud behavior.
- Added Phase 2 contract tests for settings isolation, outbox persistence, habit persistence/mutations, transition mutations, and widget/focus isolation.

## Repository changes in Phase 1

- New local persistence boundary: `TenoraDataSchema.swift`.
- New backup and restore implementation: `TenoraDataArchive.swift`.
- Data & Privacy now offers both export and confirmed restore.
- App startup now has a recovery state instead of deleting or silently replacing a failed persistent store.
- Habit progress refresh preserves retired game fields.
- Task focus and transitions can be safely reloaded after restore.
- Xcode project regenerated from `project.yml` to include the new source and tests.
- Planning documents updated with verified implementation status and remaining gates.

## Verified baseline

### Phase 2 verification

- Unsigned generic-device Debug build: passed.
- Final unit suite: 105 executed, 105 passed, 0 failed or skipped on iPhone 16 Pro / iOS 18.3.1.
- UI suite: 9 executed, 9 passed, 0 failed in the post-refactor full run.
- Combined current coverage: 114 tests (105 unit + 9 UI).
- Final unit result bundle: `/tmp/TenoraPhase2FinalUnitTests3/Logs/Test/Test-Tenora-2026.10.21_14-15-14--0500.xcresult`.
- The full post-refactor run passed before the final collision-proof profile-path encoding test was added; that last change does not alter offline UI behavior and is covered by the final unit run.

The new Phase 2 tests prove legacy preference adoption only by the offline profile,
cross-profile settings isolation, collision-free provider-subject storage paths, durable
and profile-separated outbox recovery, repository persistence/mutation contracts, and
active-profile widget/focus isolation.

### iOS build

**Command shape:** `xcodebuild` for the `Tenora` scheme, generic iOS device, Debug, unsigned, isolated Derived Data.
**Result:** Passed (`exit 0`) after Phase 1 changes.
**Coverage:** Compiled the Tenora app and its explicit TenoraWidgets dependency using the installed iOS 26.5 SDK with deployment target iOS 17.

### iOS unit tests

**Environment:** iPhone 16 Pro simulator, iOS 18.3.
**Result:** 96 executed, 96 passed, 0 failures.

Tested areas include:

- SwiftData task repository behavior and backward Codable compatibility;
- priority, capacity, availability, buffers, working hours, overnight shifts, and DST;
- resurfacing, reminders, reviews, return triggers, and day horizon;
- task store persistence, focus, Hold My Place, Just Start, notification actions, and recovery;
- habit schedules, prior-day completion, correction, and practical progress;
- calendar store access/filter behavior and transition persistence;
- widgets, routes, and Agent Bridge snapshot privacy/scopes.

New Phase 1 coverage includes complete backup/restore semantic equality, checksum
tampering, orphan completion rejection, old unversioned store reopening with task tags,
and preservation of retired XP/level fields.

### iOS UI tests

**Environment:** iPhone 16 Pro simulator, iOS 18.3.
**Result:** 9 executed, 9 passed, 0 failures.

Passing flows:

- capture, schedule, complete, and open review;
- practical habit dashboard and prior-day check-in;
- Inbox swipe-to-complete;
- Just Start using the smallest next step;
- Lost Track Recovery;
- capture interruption and Hold My Place continuity;
- “I'm stuck” to short start;
- setting one weekday as off and persisting it across relaunch.

Test result bundle:

`/tmp/TenoraPhase1FullTests/Logs/Test/Test-Tenora-2026.10.21_12-13-44--0500.xcresult`

Combined result: 105 tests passed (96 unit + 9 UI), 0 failed, 0 skipped.

### Agent Bridge build and tests

- `npm run build`: passed (`tsc -p tsconfig.json`, exit 0).
- `npm test`: 6 executed, 6 passed, 0 failures.
- The first sandboxed backend test attempt failed because `tsx` could not create a local IPC socket (`EPERM`). The same test command passed when rerun with the required local permission. This is an execution-environment constraint, not a backend test failure.

The six tests cover OAuth challenge scopes, read-only MCP tool advertisement/structured results, per-user in-memory lookup behavior, search, current context, and the no-snapshot empty state.

They do **not** exercise a real PostgreSQL instance, database role, forced RLS policy, migrations, backup/restore, rate limiting, or Render deployment.

## Warnings and blockers

### Phase 1 release disposition

1. **Historical fixtures and physical restore drill:** explicitly waived for the first release because existing development data may be discarded.
2. **Required release check:** uninstall the development build from the test device, install the release candidate into a clean container, and complete the core-flow smoke test.
3. **Task tag warning remains in frozen V1.** Passing tests can emit: `Could not materialize Objective-C class named "Array" from declared attribute value type "Array<String>" of attribute named tags`. A custom-transformer attempt changed the schema signature, so the representation remains unchanged for V1.
4. **Future obligation:** fixture-based, preservation-first migration testing becomes mandatory after the first public release. This waiver must not be reused for production user data.

### P1 before cloud beta

1. The normal-app account client, development Supabase schema, and signed-device lifecycle are verified; deletion/export, administrative revocation operations, and staging/production setup remain before cloud beta.
2. Production incremental and bidirectional client sync is not enabled. Local/server
   tombstones, durable mutation receipts, a transactional local journal, conflict
   responses, transport, and deterministic convergence proof exist. Only an explicit
   Debug launch argument can exercise the development lifecycle.
3. Household and personal-data RLS suites run against the development database; CI against
   an isolated ephemeral/staging database remains missing.
4. Local state is fragmented across SwiftData, standard defaults, App Group defaults, Keychain, and EventKit.
5. Widget snapshots are local-profile namespaced and blanked before a profile switch; household-scoped widget behavior does not exist yet.
6. Privacy manifests and App Store disclosures describe the current local-only default and must be reassessed before cloud data collection.
7. iOS build/test does not currently run in repository CI.

### P2 before finance

1. No financial threat model, provider, consent model, retention/deletion policy, or compliance review.
2. No restricted finance schema/service, KMS-backed token storage, webhook verification, audit log, or step-up authentication.
3. Household privacy/authorization and recovery must be proven first.

## Feature status checklist

### Implemented

- [x] SwiftUI five-tab app and settings/detail navigation
- [x] Local SwiftData task and habit persistence
- [x] Task capture/edit/complete/delete and Inbox actions
- [x] NOW priority and capacity recommendation
- [x] Per-day/overnight working schedule
- [x] Keep in front, smallest next step, Hold My Place, Just Start
- [x] “I'm stuck” and Lost Track Recovery
- [x] Resurfacing, return triggers, reviews, and transition plans
- [x] Practical habit schedules, history, prior-day correction, and reminders
- [x] EventKit calendar read/filter/availability integration
- [x] Local actionable notifications
- [x] NOW and Habits widgets
- [x] Add Task App Intent and deep links
- [x] Versioned, checksummed local backup; validated restore; destructive reset
- [x] Disabled, opt-in, read-only Agent Bridge prototype
- [x] Adult household creation, invitations, membership exit/closure, and ownership transfer
- [x] Explicitly separate household-task and household-routine authorization plus initial iOS clients
- [x] Private personal-sync server contract and evidence-bound starting-copy decision with typed disabled iOS transport; all iOS gates remain off

### Partial

- [x] Authentication foundation: normal-app Apple/Supabase client, live development schema, authorization checks, and signed-device lifecycle are verified
- [~] Backend: household collaboration commands plus an unused private personal-sync
  contract exist in development; production operations and client reconciliation remain
- [~] Cloud data: the Agent Bridge snapshot remains separate; the normal app has a typed,
  gated personal-sync contract and an explicit Debug-only upload/download test path, but
  no production path
- [~] Data portability: comprehensive local backup/restore is implemented; cloud lifecycle remains, while the pre-release physical-device history drill was waived
- [~] Gamification: legacy data retained, current UI intentionally removed
- [~] CI: backend workflow only; no iOS CI
- [x] Automated test gate: the focused personal-sync suite is 54 tests green and the
  complete unit target is 212 tests green; the latest full UI run remains 10 tests green

### Missing

- [ ] Production verification, deletion/export, and operations for Tenora accounts
- [~] Shared collaboration: tasks support create, edit, assign, complete/reopen,
  soft-remove, named activity, and append-only comments; routines support weekday
  scheduling, assignment, detail editing, dated completion/reopen, pause/resume, archive,
  and complete paginated history. Realtime/offline reconciliation and full conflict UX
  remain.
- [ ] Bidirectional offline collaboration sync
- [ ] Server push for remote changes
- [~] Multi-device restore/account switching: deterministic checkpoint isolation,
  restore invalidation, and two-device convergence pass; signed-device service testing remains
- [ ] Privacy-safe household availability
- [~] RLS integration and adversarial authorization tests: development suites exist;
  ephemeral CI and production-environment verification remain
- [ ] Financial integration platform and controls

## Next decision point

Keep all three personal-sync gates off. The next safe boundary is now entirely validation:
run the documented two-device matrix through the explicit development lifecycle on signed
devices against the development service, including interruption and recovery checks. Provision
staging/production and finish deletion/export, monitoring, backup, and disclosure gates
before any public cloud beta.

### Phase 4 signed-device validation harness

- Added a development-only first-device/second-device checklist beside the existing sync
  controls. Tenora automatically records the initial cloud checkpoint and a later monotonic
  checkpoint, while forced-quit recovery and cross-device convergence require explicit
  tester confirmation.
- Persisted only an opaque run ID, role, timestamps, and cursor revisions in a profile-
  isolated local record. Account IDs, record IDs, content hashes, payloads, titles, and
  notes are excluded.
- Kept the harness inert without the explicit Debug launch argument. It does not change
  the three disabled production gates or substitute for the manual two-device result.
- Verification: all 53 focused personal-sync tests and all 211 unit tests pass with zero
  failures or skips. The unsigned generic-device Release build also succeeds.

### Phase 4 portable validation evidence

- Added an Export validation report action to the development-only checklist so each
  signed device can save its rollout result as versioned JSON.
- The report contains only device role, timestamps, monotonic cloud checkpoint revisions,
  and completion flags. It excludes the local run ID, profile/account identifiers, record
  identifiers, hashes, payloads, and private content.
- The artifact is diagnostic evidence rather than proof of content equality; testers must
  still compare the devices and complete the signed-device matrix.
- Verification: all 54 focused personal-sync tests and all 212 unit tests pass with zero
  failures or skips. The unsigned generic-device Release build also succeeds.

## Universal iPad rollout — Phase 1 complete

**Date:** December 16, 2026

- Changed the Tenora app, share extension, and widget extension from iPhone-only to
  universal iPhone/iPad destinations in the XcodeGen source of truth and regenerated the
  checked-in Xcode project.
- Preserved the five-section tab bar in compact windows. Regular-width iPad windows now
  use a native split view with a persistent, selectable sidebar for Today, Inbox, Saved,
  Calendar, and Habits. Narrow iPad multitasking windows automatically return to the
  compact tab layout.
- Reused one typed top-level section model for tab selection, sidebar selection, deep
  links, widget/notification routes, and recovery actions so navigation cannot drift
  between device classes.
- Added Command-N for task capture and Command-Shift-N for thought capture when a hardware
  keyboard is attached.
- Added readable maximum content widths and adaptive margins across the primary screens,
  settings, editors, task details, recovery tools, habits, and household surfaces. Compact
  iPhone and narrow-window layouts keep their existing edge-to-edge behavior.
- Added pointer-friendly context menus for Saved items and habits so common actions do not
  depend on touch-only swipe gestures.
- Added focused iPad UI coverage for all five sidebar destinations, portrait and landscape
  navigation, the compact-window navigation branch, Command-N task capture, dark appearance,
  and accessibility text sizing.

Verification:

- iPad Pro 11-inch (M4), iOS 18.3 simulator: universal app, widget, share extension,
  unit-test target, and UI-test target build for testing passed.
- iPad Pro 11-inch (M4), iOS 18.3 simulator: 248 unit tests and 5 focused adaptive-navigation
  UI tests passed with 0 failures.
- The focused UI suite exercises both orientations, regular and compact navigation, dark
  mode at accessibility XXXL, every primary destination, Settings, and Command-N capture.
- iPhone 16 Pro, iOS 18.3 simulator: the focused large-text task-capture/tab-navigation
  and Saved capture UI regression tests passed with 0 failures; compact layouts use the
  unchanged phone presentation path.
- Unsigned generic-device Release build and universal package inspection passed for the app,
  widget extension, and share extension.

**Disposition:** Phase 1 implementation and automated validation are complete. A short
signed physical-iPad pass for real pointer feel, external-keyboard behavior, Split View,
Stage Manager, and rotation remains a release acceptance check; it is not an implementation
blocker for beginning the next phase.

## Universal desktop rollout — Phase 2 complete

**Date:** December 16, 2026

- Enabled Mac Catalyst for Tenora, its widget and share extensions, and both test targets
  while preserving the existing production bundle identifiers and Apple team.
- Set macOS 14 as the supported desktop baseline and registered Tenora in the Productivity
  category for Mac distribution.
- Reused the adaptive split-view architecture from Phase 1 so the Mac app opens with native
  sidebar navigation, readable content widths, pointer context menus, and the same Tenora
  visual language rather than a stretched phone interface.
- Added a desktop command system: Command-N creates a task, Command-Shift-N captures a
  thought, Command-comma opens Settings, and Command-1 through Command-5 select Today,
  Inbox, Saved, Calendar, and Habits. The commands also remain available to hardware-
  keyboard users on iPad.
- Added focused Mac Catalyst UI coverage for sidebar navigation, task capture, and Settings.
  The test bundle is ready for CI or a Mac whose Privacy & Security automation permission
  allows XCTest to control Tenora.
- Kept all production personal-sync feature flags disabled. This phase delivers the desktop
  application surface; automatic personal-data convergence between Mac, iPhone, and iPad
  remains behind the existing signed two-device safety gate.

Verification:

- Mac Catalyst build-for-testing passed for the app, widget, share extension, unit-test
  bundle, and UI-test bundle.
- Mac Catalyst unit suite: 248 tests passed with 0 failures.
- Signed Mac Catalyst interaction and visual gate passed: launch, native sidebar, all five
  destinations, Command-2 navigation, Command-N task capture, the Tenora/Navigate menus,
  Settings, and the Settings Done action were exercised in the built app.
- The focused Mac XCTest UI runner built successfully. Execution was blocked by this Mac's
  local Accessibility/Automation permission while enabling automation mode, so the same
  interactions were verified directly against the signed app rather than misreporting an
  XCTest pass.
- Unsigned generic Mac Catalyst Release build passed. The resulting universal arm64/x86_64
  app uses `com.tenora.app`, is categorized as Productivity, and embeds the correctly named
  `com.tenora.app.widgets` and `com.tenora.app.share` extensions.
- iPad Pro 11-inch (M4), iOS 18.3 simulator: all 5 adaptive-navigation UI tests passed with
  0 failures, including Command-N capture.
- iPhone 16 Pro, iOS 18.3 simulator: both focused accessibility/capture regression tests
  passed with 0 failures.

**Disposition:** Phase 2 implementation and code-level validation are complete. A signed
distribution archive and a short physical-Mac acceptance pass remain release operations,
not implementation blockers. Cross-device personal sync is intentionally not enabled by
this phase.

## Universal continuity rollout — Phase 3 implementation complete

**Date:** December 16, 2026

- Extended the existing development-only private-sync acceptance flow across iPhone, iPad,
  and Mac without changing the source of truth or enabling production cloud collection.
- Added strict decoding and comparison for the two portable, content-free validation
  reports. Tenora now requires distinct first/second-device roles, a complete recovery and
  convergence checklist on each device, valid forward-moving cursor evidence, and the same
  latest cloud checkpoint.
- Added **Compare another device's report** to the development sync test in Data & Privacy.
  A successful comparison displays the shared checkpoint; a stale, incomplete, duplicate-
  role, unsupported, or mismatched report gives a specific recovery message.
- Kept report comparison privacy-preserving. It does not import or persist account IDs,
  local profile IDs, record IDs, hashes, mutation payloads, task titles, habit names, notes,
  or other user content. The shared checkpoint summary exists only in the current view.
- Reviewed the current Supabase changelog. Supabase Swift 3 remains a public alpha with
  breaking API changes, so Tenora remains pinned to stable Supabase Swift 2.55.4 for this
  acceptance phase.
- Preserved every production safeguard: `personalSyncSetupEnabled`,
  `personalSyncReadEnabled`, and `personalSyncWriteEnabled` remain false; Release builds
  cannot activate the development lifecycle; no shared scheme contains the opt-in launch
  argument.

Verification:

- Focused `PersonalSyncFoundationTests`: 59 tests passed with 0 failures.
- Full iOS unit target: 252 tests passed with 0 failures.
- Mac Catalyst build-for-testing passed for the complete app, widget, share extension,
  unit-test bundle, and UI-test bundle.
- Unsigned generic iOS Release build passed, confirming the new comparison path compiles
  while the development sync lifecycle remains unavailable in Release.
- No Supabase migration, grant, RLS policy, hosted data, or project setting changed in this
  phase.

**Disposition:** Phase 3's cross-platform continuity implementation and automated proof are
complete. Activation remains correctly blocked on the documented signed same-account
two-device exercise and production privacy/operations gates; code completion is not treated
as permission to upload personal data.

## Personal cross-device sync — signed beta enabled

**Date:** December 16, 2026

- Enabled the existing personal-sync setup, read, and write paths for signed beta builds on
  iPhone, iPad, and Mac Catalyst. The development validation controls remain unavailable in
  Release builds.
- Kept cloud collection consent-based. Signing in alone does not upload personal data; the
  user must first create the safety backup, inspect the cloud state, and explicitly choose
  which copy becomes authoritative.
- Preserved the no-merge starting-copy rule. The first device may seed an empty private cloud
  copy. A later device must explicitly choose the existing cloud copy and confirm replacement
  of its local task and habit data.
- Added production lifecycle triggers: foreground activation reconciles immediately, an open
  app checks for changes every 60 seconds, and a local task or habit change schedules an
  upload after a one-second debounce. A suspended device catches up when Tenora next opens.
- Added a normal Release-build Personal Sync status surface under Data & Privacy, a direct
  Account link to manage sync, a manual **Sync now** action, and accurate storage/scope copy.
- Kept the beta scope intentionally narrow: tasks (including notes and continuity fields),
  habits, habit check-ins, and retained habit progress synchronize. Saved captures and media,
  imported calendar events, app settings, working schedules, attention preferences,
  transition plans, and transient focus state remain device-local.
- Preserved the server-side safety model: authenticated ownership is derived by the database,
  raw mobile table access remains unavailable, and the app uses the existing owner-scoped
  RPC boundary, durable outbox, cursor, retry, idempotency, and conflict rules.
- Added an emergency execution policy so a production build can still construct the lifecycle
  in a fully disabled mode without calling remote services.

Verification:

- Focused `PersonalSyncFoundationTests`: 59 tests passed with 0 failures.
- Full iOS unit target: 252 tests passed with 0 failures.
- Unsigned generic iOS Release and universal Mac Catalyst Release builds passed for the app
  and its embedded extensions.
- The production-path tests now prove upload staging, inbound replay, current-state
  publication, repeated synchronization, and the emergency-disabled no-network policy.
- Live database preflight through the connected Supabase tooling was blocked by a stale
  Postgres connector credential (`28P01`) even though the project reports healthy. No remote
  schema, RLS policy, grant, data, or project setting was changed during this slice.

**Disposition:** The consent-based cross-device sync implementation is enabled for signed
beta use. Before public App Store rollout, complete the documented same-account TestFlight
exercise on two physical devices, verify convergence in both directions, restore from the
safety backup once, and re-run the live Supabase policy/advisor preflight after refreshing the
connector credential.

## Personal sync production setup simplified

**Date:** December 16, 2026

- Replaced the visible safety-backup, cloud-check, and starting-copy sequence with one
  **Enable Sync** action under Data & Privacy.
- Tenora now creates and verifies the recovery backup and checks the private cloud copy in
  the same user-initiated flow.
- When the cloud is empty, Tenora uploads this device automatically. When this device has no
  personal sync records and the cloud does, Tenora adopts the cloud data automatically.
- When both copies contain records, Tenora asks before replacing local tasks, habits, and
  check-ins. Canceling keeps sync off; it never silently chooses between competing copies.
- Added **Turn Off Sync on This Device** without deleting the user's cloud copy.
- Kept sign-in separate from sync consent and preserved the existing recovery backup,
  evidence binding, owner-derived RPC authorization, RLS, outbox, cursor, retry,
  idempotency, and conflict protections.
- Added deterministic coverage for all three automatic setup decisions.

Verification:

- Focused `PersonalSyncFoundationTests`: 60 tests passed with 0 failures.
- Full iOS unit target: 253 tests passed with 0 failures.
- Unsigned generic iOS Release and universal Mac Catalyst Release builds passed.

**Disposition:** The production setup UX now matches the intended final behavior. Internal
content-free validation controls remain Debug-only test tooling and are not part of the
customer setup flow.

## Build 8 uploaded for iPhone, iPad, and Mac internal testing

**Date:** December 16, 2026

- Archived and uploaded Tenora 1.0.0 build 8 for iPhone and iPad. App Store Connect accepted
  the package and began processing it.
- Added the required App Sandbox entitlements to the Mac Catalyst app, widget, and share
  extension, then archived a universal arm64/x86_64 Mac build. App Store Connect accepted
  the corrected package and began processing it.
- Added a reusable, secret-free App Store Connect export configuration so the same upload
  settings can be reproduced for later builds.
- Updated the account/privacy UI test to assert the current opt-in Personal Sync language
  instead of the retired local-only wording.
- Re-ran the 253-test unit suite with zero failures. The iPhone UI suite covers 23 active
  scenarios, with 7 platform-specific scenarios skipped by design.
- Woke the live Supabase project, confirmed Auth health and direct SQL connectivity, and
  completed the security, performance, and health advisor checks. No critical issue was
  reported. Password breach protection and intentional authenticated RPC exposure remain
  documented pre-public-release review items.

**Disposition:** Both platform packages are in App Store Connect processing and are ready
for the internal TestFlight acceptance matrix once processing completes. This upload does
not by itself clear build 8 for external testing or public release.
