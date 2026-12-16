# Tenora Family Transition — Architecture Decisions

**Status:** Proposed decisions from the October 21, 2026 audit.
Implementation should not begin until the product owner accepts or amends these decisions.

## D-001 — Use a hybrid local-first architecture

**Decision:** Keep an on-device database for responsive offline behavior and add an authoritative cloud collaboration store for authenticated data.

**Why:** Tenora's personal attention loop must work without a network. Household members nevertheless need a common source of truth, authorization, revocation, auditability, and cross-device reconciliation.

**Consequences:**

- SwiftData remains a local materialized store, not the sole source of truth for shared records.
- A sync engine needs an outbox, cursor-based inbound changes, tombstones, retries, idempotency, and conflict rules.
- Personal-only mode remains supported.

## D-002 — Use PostgreSQL as the household system of record

**Decision:** Model identities, households, memberships, records, assignments, completions, invites, and audit events relationally in PostgreSQL.

**Recommended managed implementation:** Supabase Postgres + Auth + Realtime/Edge Functions for the first household platform, while keeping an application-owned service/repository layer so the app is not coupled directly to vendor-specific types.

**Why:** Household membership and future financial records are relational and permission-heavy. PostgreSQL provides constraints, transactions, row-level security, mature backup tooling, and an appropriate future home for ledger-like data. Supabase currently provides a maintained Swift client, authentication, Postgres row-level security, and realtime primitives in one managed surface. Its documentation explicitly requires RLS on exposed tables and supports private realtime channels; those controls match the household boundary when implemented and tested carefully.

**Alternatives considered:**

| Option | Assessment |
|---|---|
| SwiftData + CloudKit sharing | Lower initial Apple-only effort, but a poor fit for server-side financial webhooks, non-Apple access, explicit household roles, SQL constraints, and centralized audit/control. |
| Existing Auth0 + Render + Neon | Technically viable and reuses the prototype, but Tenora would own more custom session, sync, API, realtime, operations, and authorization code. Prefer this only if retaining Auth0 is a hard business requirement. |
| Firebase | Strong mobile/offline tooling, but household permissions and future finance are more naturally modeled and audited relationally; complex security rules would duplicate relational logic. |
| Agent Bridge snapshot table | Reject. It stores one replaceable JSON snapshot per user and has no household or mutation protocol. |

**Security caveat:** Supabase is not secure by default merely because it supports RLS. Every exposed table needs explicit grants and least-privilege RLS policies. Authorization must use immutable membership records or trusted app metadata, never user-editable metadata. Secret/service credentials remain server-only. See the current [Supabase RLS guide](https://supabase.com/docs/guides/database/postgres/row-level-security), [security guidance](https://supabase.com/docs/guides/security/product-security), and [Realtime authorization guide](https://supabase.com/docs/guides/realtime/authorization).

## D-003 — Separate identity from domain ownership

**Decision:** Use application UUIDs for `users`, `households`, and records. Store authentication identities in a mapping table such as `user_identities(provider, provider_subject, user_id)`.

**Why:** Auth providers can change. Records and household memberships must survive provider migration, account linking, or the addition of Sign in with Apple.

**Consequences:** Never use an Auth0 `sub` or Supabase Auth UUID as the only domain identifier on tasks, habits, or households.

## D-004 — Make every collaborative record's scope explicit

**Decision:** Records use an explicit scope:

- `personal`: visible only to the owner.
- `household`: visible to authorized members of one household.
- `selected_members`: deferred until product need justifies its complexity.

Every scoped record also carries `owner_user_id`, nullable `household_id`, `created_by`, `updated_by`, `version`, timestamps, and a deletion tombstone.

**Why:** Inferring privacy from a nullable owner or screen location is unsafe. Explicit scope enables consistent UI and database policy.

## D-005 — Existing records migrate as personal/private

**Decision:** All records that predate household support remain personal. No migration may automatically share tasks, notes, habits, calendar details, working hours, focus state, or game history.

**Why:** Consent cannot be inferred from joining a household.

## D-006 — Preserve personal attention state outside the household model

**Decision:** Keep these per-user and private by default:

- capacity mode and selection time;
- focused task and recovery/last-left state;
- working schedule;
- task notes and “why I stopped” context;
- private habits and habit history;
- calendar selection and event titles;
- reminder/recovery preferences;
- Agent Bridge sharing preferences and tokens.

Shared tasks may still have per-member presentation state, such as “keep this in front for me,” stored separately from the shared task.

**Why:** One adult's executive-function support should not become household surveillance or cause another adult's preferences to overwrite theirs.

## D-007 — Introduce explicit SwiftData schema versioning before adding fields

**Decision:** The first implementation phase creates a `VersionedSchema` and `SchemaMigrationPlan` representing the exact audited models before any household fields or sync metadata are added.

**Why:** The current `ModelContainer` lists model types directly and relies on inferred migration. Adding ownership and sync fields without a frozen baseline creates an avoidable data-loss risk.

**Consequences:** After the first public release, migration tests must open fixture stores created by the prior app version. The non-failing Core Data warning for `StoredTask.tags: [String]` must be resolved or explicitly transformed in a versioned migration before changing that field.

## D-008 — Use an incremental, idempotent sync protocol

**Decision:** Do not upload whole app snapshots for collaboration. Sync operations should carry stable record UUIDs, client mutation IDs, base/server versions, and deletion tombstones. The server returns a monotonic cursor/revision for incremental downloads.

**Conflict defaults:**

- Independent records merge independently.
- Scalar fields use server-validated optimistic concurrency; simple non-overlapping changes can merge.
- Completion/activity events are append-only and idempotent.
- Deletes are tombstones retained through a defined synchronization window.
- Irreconcilable simultaneous edits create a visible conflict instead of silently discarding data.

## D-009 — Keep the Agent Bridge isolated

**Decision:** The disabled Agent Bridge remains a separate, opt-in, read-only integration experiment. Its `tenora_snapshots` table and `tasks:read`/`tasks:sync` scopes are not extended into household storage.

**Why:** It has useful OAuth and RLS lessons, but its replace-one-snapshot design cannot provide collaborative mutations, conflict handling, invites, membership revocation, or record-level privacy.

**Future:** After the household API is secure, a new agent integration can query permitted records through the same authorization service. It must never receive more access than the connected user.

## D-010 — Share calendar availability, not calendar content, by default

**Decision:** EventKit remains device-local. If household scheduling needs availability, upload coarse busy/free intervals with expiration and no title, notes, attendee, calendar name, or external identifier unless the user separately opts in.

**Why:** A calendar often reveals medical, work, school, religious, or relationship information. A household usually needs availability, not event content.

## D-011 — Treat finance as an isolated later phase

**Decision:** Financial provider access is server-mediated and separated into a restricted schema/service. The iOS app never stores provider secrets or raw banking credentials.

**Required controls before finance work:** explicit consent, short-lived link tokens, encrypted provider tokens in a managed secret/KMS boundary, webhook signature verification, idempotent ingestion, least-privilege service roles, audit logs, retention/deletion rules, incident response, and legal/compliance review.

**Why:** Household productivity data and financial data have different risk, retention, and support requirements. The first household release should not inherit financial blast radius.

## D-012 — Preserve legacy gamification data without reviving it

**Decision:** Keep `StoredPlayerProgress`, `StoredGameUnlock`, `HabitCompletion.xpAwarded`, and `Habit.difficulty` through local and cloud migrations. Do not display, reset, or delete them as part of household work.

**Why:** The current habit UI is intentionally practical rather than gamified, but prior user data may exist. Preservation is cheaper and safer than an irreversible cleanup.

## D-013 — Use feature flags and staged rollout

**Decision:** Account creation, cloud backup, household creation, invites, and shared mutations ship behind independent server-controlled gates. The local-only path remains available until import and rollback metrics are proven.

**Why:** Authentication, migration, and synchronization fail differently. Independent gates reduce the recovery surface.

## D-014 — Make authorization verifiable at the database boundary

**Decision:** RLS policies use membership tables and record scope, with both read predicates and mutation checks. Service-only webhook operations use a non-exposed schema and a narrowly scoped role. Tests attempt cross-user, cross-household, revoked-member, stale-token, and ownership-transfer attacks.

**Why:** UI hiding and API route checks are insufficient against broken object-level authorization.

## D-015 — Keep secrets and private tokens out of shared storage

**Decision:** OAuth access/refresh tokens remain in the iOS Keychain or a server-side encrypted secret store according to their use. They are never synchronized as ordinary user data, written to logs, or copied into household records.

## D-016 — Freeze the released local representation as schema V1

**Decision:** `TenoraSchemaV1` uses the exact model representation already present in
existing stores, including the inferred `[String]` representation for task tags. The
Core Data materialization warning is documented but the field is not silently changed
inside V1.

**Why:** A trial replacement with a custom transformer changed the schema signature and
caused an existing simulator store to fail during startup. Preserving readable user data
has higher priority than suppressing a non-failing warning.

**Consequence:** A future V2 must move tags to an explicitly supported representation
through a tested migration. That migration cannot ship until fixtures from the last
distributed app pass empty, typical, large, and legacy-game upgrade tests.

## D-017 — Initial release may start with a clean local store

**Decision:** The product owner confirmed on October 21, 2026 that current development
data does not need to survive the first public rollout. Existing simulator and test-device
installations may be removed before installing the release candidate.

**Why:** Tenora has not established a production-data preservation requirement for the
current local datasets. Requiring physical-device recovery drills and historical fixture
capture would delay the initial release without protecting user data that must be retained.

**Guardrail:** This is a one-time pre-release decision, not permission for future builds
to delete user data automatically. The versioned schema, backup/restore, safe startup,
and preservation-first migration rules remain in the codebase for all post-release data.

## D-018 — Namespace local state before introducing identity

**Decision:** Every local persistence surface now accepts a `LocalProfileID`. The existing
installation is the stable `offline` profile; future authenticated profiles use separate
SwiftData files, versioned settings keys, outbox files, widget snapshots, focus state, and
pending action queues.

**Why:** Authentication must not be allowed to arrive before local isolation. Otherwise,
sign-out or account switching could expose one adult's focused task, habits, schedule, or
widget content to another adult using the same device.

**Compatibility:** Only the `offline` profile may read and mirror the pre-namespace
UserDefaults keys. Authenticated profiles never fall back to those keys. This bridge stays
for at least one stable release and must be removed through an explicit later migration.

**Consequence:** Phase 2 creates local profiles and an outbox but does not create accounts,
send mutations, or change the source of truth. Phase 3 owns identity/session lifecycle;
Phase 4 must make local-record and outbox writes transactionally consistent before sync is enabled.

## D-019 — Optional adult identity does not imply cloud storage

**Decision:** Phase 3 uses native Sign in with Apple through Supabase Auth, but creates only
a stable Tenora adult identity and an explicit local-profile association. Signing in does
not upload productivity data, enable the mutation outbox, create a household, or change
the local source of truth.

**Why:** Identity and synchronization fail differently and require different consent.
Separating them keeps local Tenora useful during outages and prevents a sign-in button
from making a misleading privacy promise.

**Consequence:** The account UI states that data remains on-device. Supabase configuration
may be omitted to ship a local-only build. Production account status remains blocked until
the external project, Apple capability, migration, and RLS tests are verified.

## D-020 — Local profile association is explicit and interruption-safe

**Decision:** A signed-in adult must choose which local profile to associate. The mapping
is persisted as `pending` then `complete`, one completed profile may belong to only one
account, and a cross-profile session privacy-locks content until restart completes.

**Why:** Silently binding the active store risks data duplication and cross-account
exposure. A two-step local marker supports retry without moving or deleting records.

**Consequence:** Live in-memory profile replacement is deferred. The protected switch is
completed through a normal app reopen after widgets are blanked and the active namespace
is changed.

## D-021 — Add sync metadata as a private sidecar

**Decision:** SwiftData V2 adds one `StoredSyncMetadata` sidecar keyed by entity type and
stable record ID. The V1 task, habit, completion, player-progress, and unlock models remain
unchanged. Startup idempotently inventories those records as `personal` and `localOnly`.

**Why:** This keeps the first Phase 4 migration additive and reversible. It also avoids
putting cloud ownership onto a record merely because a user signed in. Cloud owner IDs,
household IDs, server versions, and acknowledgements remain empty until a separate,
explicit sync consent flow succeeds.

**Guardrail:** Sync reads and writes are independently disabled. Local repositories may
maintain sidecar state and tombstones, but no code may transmit content until the outbox
and local-record write are transactional, reconciliation is proven, and the user opts in.

## D-022 — Keep sync mutations in the local database transaction

**Decision:** Phase 4 stores mutation envelopes in SwiftData V2. Task and habit repositories
stage the content edit, metadata update or tombstone, and mutation before one `ModelContext`
save. The Phase 2 file queue is imported idempotently and cleared only after all destination
inserts succeed.

**Why:** Saving content and then writing a separate file can lose the intent to sync after a
crash, while writing the file first can upload a change the local database rejected. One
transaction eliminates that split-brain window for the initial personal-sync entities.

**Consequence:** Transition plans still use their existing local preference store and are
not in the initial personal-sync entity set. They need an explicit storage migration before
they can receive the same transaction guarantee.

**Enforcement:** Transactional staging is no longer a protocol fallback to ordinary
`enqueue`. File-backed and other nontransactional queues must reject `stage`, and the task
and habit repositories roll back their pending SwiftData changes if staging or saving
fails. This prevents a future dependency substitution from silently recreating the
content/outbox split-brain window.

## D-023 — Use narrowly exposed transactional RPCs for household invitations

**Decision:** Invitation creation, preview, acceptance, and revocation are authenticated
Postgres RPCs rather than direct table writes. They use `SECURITY DEFINER` intentionally so
each command can lock and mutate invitation, membership, and audit rows atomically while
clients retain no table mutation privileges.

**Why:** RLS alone cannot safely return a one-time raw token, consume it once, update a
membership, and append an audit event as one indivisible operation without granting broad
direct-write access. The RPCs derive the actor from `auth.uid()`, reject anonymous-auth
sessions, re-read current membership state, use an empty `search_path`, and are executable
only by the authenticated role.

**Advisor exception:** Supabase intentionally reports these commands under
`authenticated_security_definer_function_executable`. This warning is accepted only for
the four named invitation RPCs and must be re-reviewed whenever their bodies, grants, or
parameters change. All other privileged helpers remain in the unexposed `private` schema.

**Token handling:** Creation returns 32 random bytes encoded as hexadecimal. Only a SHA-256
hash is stored. Tokens expire within 30 days, are single-use, and never grant access without
a separately authenticated adult account.

## D-024 — Require consent for the single household owner role

**Decision:** Each active household has exactly one owner. Only that owner can request a
transfer to a named active adult or admin, and the role changes only after the recipient
accepts. One request may be pending for seven days. The owner may cancel, the recipient may
decline, and the first committed terminal action wins. Acceptance makes the former owner
an adult member.

**Why:** Ownership controls destructive and recovery-sensitive household actions. A
transactional, consent-based handoff prevents surprise promotion, concurrent owners, and
orphaned households. Stable user IDs authorize the transition; preferred names make the UI
understandable but are never used as authority.

**Privacy and audit:** Only the requesting owner and recipient may read the pending request.
Every request, acceptance, cancellation, decline, and expiry is retained in immutable
household audit history. Account names are visible only to active members of the same
household and must be distinguishable there.

## D-025 — Keep personal tasks separate from household tasks

**Decision:** The first shared-record authorization boundary uses dedicated
`household_tasks` and immutable `household_task_events` tables. Existing SwiftData tasks
remain personal and local-only; signing in or joining a household never uploads, converts,
or exposes them.

**Why:** A single mixed table would make an accidental scope change capable of exposing a
private title, note, or attention state. Separate storage makes household visibility an
explicit creation or future move/copy action and keeps the safest default structurally
enforced.

**Authorization:** Active membership is required for every shared-task read and write.
The database sets creator, updater, completion actor, timestamps, and monotonically
increasing version values. Clients cannot change household identity, hard-delete tasks,
forge history, assign work to an outsider, or retain access after leaving. Owners and
admins receive no access to an adult's existing personal task store.

**Client boundary:** The iOS app uses a separate `HouseholdTaskService`, store, model, and
screen reached from Household settings. Creation is deliberately labeled as shared with
the named household. Personal Today and Inbox task repositories do not import, query, or
write these rows. Household task updates use the server version for optimistic conflict
detection; realtime and offline reconciliation remain later work.

## D-026 — Keep personal habits separate from household routines

**Decision:** Household routines use dedicated `household_routines` and
`household_routine_completions` tables plus a separate iOS service, store, and screen.
Existing personal habits and check-ins remain local-only and are never automatically
uploaded, converted, or exposed when an adult joins a household.

**Why:** Personal habits can reveal health-adjacent routines, executive-function
patterns, and private history. Treating every habit as shareable or adding a mutable
scope flag would make accidental disclosure too easy. A distinct collaborative type
makes household visibility intentional and obvious.

**Authorization:** Active household membership is required for all routine-definition
and dated-completion reads and writes. The database assigns creators, updaters, and
completion actors; normalizes schedules; validates assignees; prevents duplicate dated
check-ins; retains household history when a member leaves; and blocks hard deletion of
routine definitions from the client.

**Client boundary:** Household routines are created and edited only from the named
household screen, which explicitly states that personal habits remain private. The edit
payload is restricted to title, notes, weekdays, and assignee. Completion and reopening
are recorded against a local calendar date, and the detail screen pages through the full
named completion history. Routine definition mutations use a server version for
optimistic conflict detection; realtime delivery and durable offline reconciliation
remain later work.

## D-027 — Store shared-task attention choices as private per-adult rows

**Decision:** “Keep in front today” for a household task is stored in
`household_task_preferences`, keyed by the authenticated adult and shared task. It is not
a field on `household_tasks`, a shared event, or a household-visible activity entry.

**Why:** The task is collaborative, but needing an extra visual reminder is personal
executive-function context. A shared pin would let one adult reorder another adult's day
and could expose attention patterns to the household.

**Authorization:** The database derives `user_id`; the client cannot submit or update it.
RLS requires active membership and permits each adult to select, insert, update, or delete
only their own row. Owners and administrators receive no override. Explicit Data API
grants expose only the columns required to set or clear the expiry. A `SECURITY INVOKER`
command performs the race-safe insert/update/delete using those same RLS policies and
column grants; it neither elevates the caller nor broadens identity-column access.

**Client boundary:** The household task store fetches attention preferences alongside
tasks, presents an isolated “Kept in Front for Me” section, and computes the end of the
current local day using the same behavior as personal tasks. Account or household changes
clear the in-memory preferences. This slice does not place shared tasks into the personal
Today repository or widgets; those integrations require the later sync and redaction work.

## D-028 — Require local safety artifacts before personal upload

**Decision:** A future personal-sync upload must first invoke the local preparation
service. That service writes and reopens a complete checksummed Tenora backup, then writes
a separate versioned reconciliation report for the active local profile. Creating these
artifacts never enables a cloud feature flag or performs a network request.

**Why:** The first upload is the point at which a local-only data set begins acquiring a
second source of truth. A verified local recovery copy must exist before that boundary is
crossed. The report makes missing metadata, live orphan metadata, profile mismatch, scope
mismatch, malformed metadata, malformed journal entries, and duplicate identifiers block
readiness instead of becoming silent loss or disclosure.

**Privacy:** The report stores counts, state totals, and SHA-256 fingerprints only. It does
not contain titles, notes, habit names, calendar content, mutation payloads, local profile
identifiers, or raw record identifiers. Content remains only in the protected local backup.
Repeated preparation produces stable per-entity fingerprints even for set-backed fields.
The app removes both artifacts during local-data deletion and invalidates the report after
a restore.

## D-029 — Expose personal sync only through owner-derived idempotent commands

**Decision:** Personal cloud records use dedicated current-state, monotonic-change, and
mutation-receipt tables. The mobile roles receive no raw-table privileges. Authenticated
commands derive `owner_user_id` from the trusted Apple/Supabase identity mapping and never
accept an owner or household identifier from the client.

**Why:** Personal tasks, habits, and progress can reveal sensitive routines and executive-
function patterns. A direct table API would make a missing filter or caller-provided owner
capable of cross-account disclosure. Durable receipts are also required so a network retry
cannot duplicate a mutation or advance a version twice.

**Contract:** Batches are bounded, valid mutation IDs are idempotency keys, mutable records
use optimistic server versions, deletes become content-free tombstones, and every valid
mutation receives an applied, conflict, or rejected acknowledgement. Cursor downloads
return current state rather than historical payload snapshots so deletion does not retain
old content in the change log. A separate inventory returns only counts and a deterministic
fingerprint for reconciliation.

**Security exception:** The three public personal-sync RPCs intentionally use
`SECURITY DEFINER` while authenticated users have no table grants. Each checks `auth.uid()`
and the mapped Tenora user, uses an empty `search_path`, scopes every read/write to that
derived owner, and is adversarially tested. The corresponding Supabase advisor warnings are
accepted only for these named commands and must be re-reviewed on signature, grant, or body
changes.

**Rollout:** Server availability does not imply consent. The iOS read and write gates stay
off until the user chooses the local/cloud data-set behavior and client reconciliation,
interruption, reinstall, account-switch, and two-device convergence tests pass.

## D-030 — Never infer or merge the personal-sync starting copy

**Decision:** A personal-sync bootstrap records exactly one of three choices: remain
device-only, seed an empty cloud copy from this device, or use an existing nonempty cloud
copy. Tenora does not offer an automatic merge and will not overwrite a nonempty cloud copy
with the device seed.

**Evidence:** A cloud choice requires an authenticated Tenora adult, a successful verified
local safety report, and a fresh content-free server inventory. The saved decision binds the
local profile, account UUID, preparation UUID, backup digest, server fingerprint, and
high-water revision. Any changed identity or evidence makes the choice stale. Refreshing
the safety backup, restoring local data, or deleting local data clears it.

**Rollout:** The typed Supabase client, planner, repository, and choice UI are compiled but
the setup, read, and write feature gates remain false. This decision does not authorize an
upload or download; a later coordinator must revalidate the evidence before every
source-of-truth transition.

## D-031 — Advance personal-sync state only after complete local application

**Decision:** The iOS client treats a batch response as one acknowledgement set. It
validates the batch and preparation IDs, schema, exact mutation-ID set, record identities,
and required status fields before changing SwiftData. Applied mutations are removed only
in that single save. Conflicts and rejections remain in the journal as blocked work with
content-free failure codes.

**Inbound cursor:** The cursor is bound to the local profile and authenticated Tenora user,
cannot regress, and contains no record content. It advances only after an idempotent inbound
applier completes. If applying content succeeds but saving the cursor fails, the next run
replays the page rather than skipping it; therefore every real inbound applier must be
transactional and replay-safe.

**Rollout:** The reconciliation coordinator receives its remote service, outbox, local
state store, cursor store, inbound applier, and execution policy explicitly. Tests use
fakes. Production does not construct or schedule it, and the setup/read/write gates remain
false. First-copy generation and real inbound model writes are now covered by D-032;
durable bootstrap orchestration, interruption/account-switch/restore coverage, and
two-device convergence are still required before enabling sync.

## D-032 — Canonicalize the first copy and reject implicit inbound merge

**Decision:** Seeding an empty personal cloud copy starts from the verified preparation,
not from a chronological replay of pre-sync edits. Tenora creates one canonical mutation
per live record or tombstone across all five supported entities. It replaces older
sync-record journal entries that are subsumed by that snapshot, preserves unrelated
transition-plan entries, uses base server version zero, and derives a stable mutation ID
from the preparation and record identity.

**Why:** Replaying an arbitrary pre-sync journal can send obsolete intermediate values and
can conflict with the snapshot it is meant to create. A canonical journal represents the
exact backed-up local truth. Stable IDs allow the server's durable mutation receipts to
make a retry safe after an uncertain response.

**Inbound rule:** A server page is decoded and applied to SwiftData as one transaction.
Equal server versions must match the already-applied local value, older versions are
ignored, and newer versions update the record and personal metadata together. Tenora
refuses to apply a page over pending mutations or local-only content and refuses account,
identity, or immutable-record mismatches. It does not call that situation a merge.

**Rollout:** These engines remain disconnected from production. A later durable bootstrap
session must preserve progress across batch boundaries and perform the separately
confirmed “use cloud” local replacement only after the verified backup. All three client
sync gates remain false.

## D-033 — Bind resumable first upload to exact snapshot mutation IDs

**Decision:** An upload-this-device bootstrap persists one content-free session containing
the account, local profile, safety-evidence identity, initial server fingerprint/revision,
and opaque IDs of the exact canonical snapshot mutations. Only those IDs may be sent by
that session. Progress is recomputed from the transactional mutation journal, advances
monotonically in batches of at most 100, and completes only after the final cursor page.

**Why:** The cloud correctly becomes nonempty after the first batch, so treating that as a
new starting-copy conflict would strand every upload larger than 100 records. Conversely,
uploading every currently queued mutation would let unrelated transition work or edits
created during bootstrap escape the verified backup boundary. Exact durable IDs solve both
problems and preserve server idempotency after an uncertain response or app restart.

**Failure rule:** A blocked snapshot mutation blocks the session visibly. Missing mutation
IDs count as confirmed only because acknowledgement application and mutation removal occur
in one SwiftData transaction. Session progress can lag that transaction and recover by
recomputation, but it cannot regress or switch accounts, profiles, evidence, or snapshots.

**Rollout:** The repository and coordinator integration are covered by injected fake
transport tests. Production construction and scheduling remain absent, and setup/read/write
gates remain false. This decision does not authorize the separate use-cloud replacement or
ongoing post-bootstrap edit upload.

## D-034 — Replace a starting copy only after independent backup and cloud validation

**Decision:** “Use existing cloud copy” has its own explicit, short-lived confirmation
after the evidence-bound starting-copy choice. Confirmation reopens and verifies the exact
profile-scoped safety backup. Execution then rechecks the selected cloud inventory,
downloads every page from revision zero, reconstructs one current record per identity,
and verifies record counts, tombstones, per-entity counts, high-water revision, and the
same SHA-256 fingerprint produced by the server.

**Local transaction:** The validated records are decoded first in an isolated in-memory
SwiftData store. One live transaction replaces only the five personal sync record
families, their metadata, and their supported sync journal entries. It preserves settings,
transition plans, and transition-plan journal entries. Cursor advancement occurs only
after that transaction commits.

**Interruption rule:** A content-free session advances monotonically through confirmed,
applying, local-applied, and complete phases. The applying phase is durable before local
mutation. After restart, Tenora may complete an already-applied transaction or repeat an
untouched transaction; changed local evidence or changed cloud evidence stops instead of
merging. The verified backup remains available for recovery.

**Rollout:** Production does not construct this service, and the setup/read/write gates
remain false. This decision authorizes no current user-data network call. Ongoing edit
compaction, convergence, account-switch, restore-invalidation, and beta recovery testing
remain required before a gate may open.

## D-035 — Serialize post-sync edits as an acknowledged per-record version chain

**Decision:** Once a personal record has an acknowledged server version, Tenora may
compact repeated local edits only while the superseded mutation is provably unsent. A
mutation that has been claimed or attempted retains its immutable ID, operation, payload,
and base version. A later edit becomes a successor and cannot upload until that predecessor
has an applied acknowledgement.

**Upload lease:** Before a network request, the journal durably marks the exact mutations
as uploading with a process lease. The coordinator selects no more than the oldest ready
mutation for each record. A different app process, or the same process after a bounded
stale interval, may recover an abandoned claim and resend the same ID. Durable server
receipts make that retry idempotent. Newer work never jumps ahead of an uploading, blocked,
or backoff-delayed predecessor.

**Version advancement:** An applied acknowledgement updates local metadata to the returned
server version, removes the acknowledged mutation, and rebases its waiting successor in
one SwiftData save. If the predecessor conflicts or is rejected, every successor is
blocked with a content-free reason. If an acknowledged delete has a queued edit behind it,
that edit becomes a visible deleted-record conflict rather than silently recreating data.
Immutable completion and unlock events deduplicate identical local envelopes; their
server identity and payload invariants remain enforced during inbound application.

**Bootstrap boundary:** Canonical first-copy mutations use base version zero and are never
compacted away by post-snapshot edits. Those edits wait behind the exact IDs recorded by
the bootstrap session and are eligible only after bootstrap reaches its completed phase.

**Rollout:** This logic remains inside the disabled coordinator foundation. It does not
enable production reads, writes, or setup. The remaining gate is the interruption,
duplicate-delivery, account-switch, restore-invalidation, and two-device convergence
proof matrix.

## D-036 — Treat a restored local copy as a new sync starting point

**Decision:** Any successful backup restore or destructive local reset invalidates the
profile's saved starting-copy choice, first-upload session, cloud-replacement session, and
inbound cursor. Restored records are inventoried again as local-only with no cloud owner or
server version. A restore cannot resume from evidence or a revision that described the
copy it replaced.

**Proof boundary:** A deterministic stateful server harness exercises the same typed batch,
acknowledgement, change-page, cursor, SwiftData journal, metadata, and inbound-applier
contracts as the disabled coordinator. It proves that a response lost after server commit
resends the same idempotency key and creates one server change; that profile/account
checkpoints cannot cross; and that two devices making independent offline edits converge
to identical records, empty outboxes, and the same cursor revision.

**Rollout:** The deterministic proof matrix closes the client-foundation gate; it is not a
substitute for a signed-device beta against the development service. Production setup,
read, and write gates remain false, and no scheduler is added by this decision.

## D-037 — Require compile-time and explicit runtime consent for development sync

**Decision:** The personal-sync lifecycle may execute the coordinator only when both
conditions hold: the app is compiled as Debug and the tester supplies the exact local
launch argument `-enable-development-personal-sync`. The three production setup, read,
and write gates remain hard-disabled. Release builds compile the development opt-in to
false, so a launch argument cannot activate sync in an archive.

**Execution boundary:** The lifecycle responds to foreground activation, account changes,
and an explicit Sync now action. Before first upload it reopens the exact recovery backup,
refreshes cloud inventory, and revalidates the account/evidence-bound choice. Reconciliation
is bounded, and inbound application reloads the visible task and habit stores. UI state is
limited to counts, checkpoints, retry times, completion times, and non-content failure
categories.

**Recovery boundary:** Blocked mutations pause instead of being overwritten. Selecting an
existing cloud copy still requires the separate replacement confirmation and is not run by
this lifecycle. The explicit argument must not be stored in a shared scheme. Signed-device
testing against the development service remains mandatory before any production gate can
be reconsidered.

## D-038 — Make cloud adoption an explicit destructive development action

**Decision:** Selecting “Use cloud copy” never replaces local data by itself and the
foreground lifecycle never invokes replacement. In an explicitly opted-in Debug build,
Data & Privacy presents a second destructive confirmation that states which local record
families will be replaced and that the copies will not be merged.

**Execution boundary:** After that confirmation, Tenora reopens the verified safety
backup, revalidates the account and selected inventory, persists the short-lived
confirmation checkpoint, downloads and validates the complete cloud snapshot in an
isolated store, and only then performs the existing atomic local replacement. Interruption
recovery continues from the evidence-bound checkpoint rather than silently starting over.

**Ongoing sync:** A completed cloud-replacement session is accepted as the durable proof
that the device has an established starting copy. Later foreground reconciliation starts
at its saved cursor and may upload or download incremental changes. An initial-upload
session likewise remains authoritative after its first batch makes the formerly empty
cloud nonempty; later launches do not incorrectly demand a new starting-copy decision.

**Rollout:** This action and its continuation path require the Debug launch argument.
Release builds remain inert, all three production gates remain false, and the two-signed-
device development-service matrix remains a manual rollout gate.

## D-039 — Keep signed-device validation evidence local and content-free

**Decision:** The explicit development sync screen may persist a per-device validation
checklist, but it stores only the device role, opaque run ID, timestamps, and monotonic
cloud cursor revisions. It never stores or exports account IDs, record IDs, titles, notes,
payloads, or content hashes.

**Boundary:** Tenora records the starting checkpoint and a later received checkpoint
automatically. A tester must still confirm forced-quit recovery and visual convergence on
both devices because a single client cannot prove either fact. Checklist completion is
test evidence only; it does not enable production sync or replace the signed-device gate.

## D-040 — Export validation evidence without exporting identity or content

**Decision:** A tester may export the current signed-device checklist as a versioned JSON
report. The portable report contains the device role, timestamps, checkpoint revisions,
and completion flags only. It deliberately excludes the local run ID, local profile ID,
account ID, record IDs, hashes, payloads, and all user content.

**Use:** The report is a troubleshooting and rollout artifact, not cryptographic proof.
It can show which checks a device reached without revealing what the user stored. Tenora
may import the other device's report and verify that the reports represent distinct roles,
are both complete, and reached the same later cloud checkpoint. Manual comparison of the
actual device contents and the signed-device gate are still required.

## D-041 — Enable consent-based personal sync for the signed cross-device beta

**Decision:** Enable setup, read, and write execution in signed builds while retaining the
existing account, backup, inventory, and explicit starting-copy boundaries. Signing in is
not consent to upload. The first device must deliberately seed an empty private cloud copy;
a later device must separately confirm replacing its local task/habit copy before ongoing
reconciliation begins. Automatic merge remains unavailable.

**Cadence:** A completed setup reconciles on foreground/account changes, shortly after a
local task or habit mutation, every 60 seconds while active, and on manual request. iOS
suspension remains authoritative: the next foreground activation catches up. This uses the
proven cursor RPC rather than introducing a second Realtime protocol during beta.

**Scope:** Tasks (including their notes and continuity fields), habits, habit completions,
and retained legacy progress/unlocks synchronize privately to the authenticated owner.
Saved captures/media, calendar events, settings, working hours, attention preferences,
transition plans, and focus state remain local. Raw server tables remain unavailable to
mobile roles; owner identity is derived inside authenticated RPCs.

**Rollback:** The three compile-time gates remain an emergency stop. Disabling them makes
the lifecycle inert without deleting local data or the server copy. Debug validation
reports remain separate evidence and never enable synchronization.

## D-042 — Make personal sync setup automatic except for competing copies

**Decision:** Replace the multi-step production setup with one **Enable Sync** action.
Tenora creates and verifies the recovery backup and reads the owner's cloud inventory
without asking the user to understand internal bootstrap concepts. If the cloud is empty,
Tenora uploads the device. If the device has no personal sync records and the cloud does,
Tenora adopts the cloud data automatically. Signing in alone still does not enable sync.

**Conflict boundary:** When both the device and cloud contain personal sync records, Tenora
does not guess or merge them. It explains that cloud adoption will replace the local task,
habit, and check-in copy and requires destructive confirmation. Canceling leaves sync off
and preserves both copies. The verified local recovery backup exists before this prompt.

**Rationale:** Backup creation, inventory inspection, and unambiguous source selection are
implementation safeguards, not useful product choices. Keeping them automatic produces the
intended final experience without weakening the evidence-bound bootstrap, owner-derived RPC,
RLS, durable outbox, cursor, idempotency, or rollback model.
