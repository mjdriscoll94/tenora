# Tenora Family Transition — Roadmap

**Planning baseline:** December 16, 2026
**Source of truth:** The five numbered product steps below define delivery order.

## Consolidated integration status

Build 8 combines the previously separated personal-beta, household, and private-sync
validation work on `main`. The automated integration gate is 253 unit tests plus 23 UI
tests. Consent-based private task/habit sync uses the production setup flow; household
cloud features still require an authenticated adult and remain separate from private
personal records.

The next implementation order is:

1. Complete the signed two-adult household lifecycle and privacy-isolation gate.
2. Complete the signed same-account iPhone/iPad/Mac personal-sync TestFlight gate.
3. Add member removal and the final administrator-role policy after those gates pass.
4. Provision staging/production operations, deletion/export, monitoring, backups,
   disclosures, and support procedures before enabling any production cloud collection.
5. Design parent-managed child profiles only after the adult permissions model is proven.

## Personal beta readiness (local-first)

**Status (December 1, 2026):** The optional scheduled-return slice is implemented without
changing one-step default capture. Tomorrow, seven-calendar-day Next week, and a selected
future date return at local 9 a.m. and are explicitly described as revisits rather than due
dates. Existing local persistence, Today resurfacing, widget isolation, notification opt-in,
and household separation remain in force. The widget keeps six-hour calendar freshness and
48-hour general cache limits while retaining only explicit scheduled returns for 24 hours
after their promised date. All 155 unit tests and the targeted Add-button UI flow pass; the
unsigned Release simulator build passes.

Remaining personal-beta gates are a physical-iPhone Today/widget date-transition check,
reminders-off/on checks, VoiceOver and large Dynamic Type, and a real week of personal use.
These are separate from the household/cloud roadmap below. No TestFlight publication,
deployment, signing change, cloud enablement, or household-data path is part of this slice.

## Product roadmap

### Step 01 — Architecture and local data isolation

**Status:** Complete. The local schema, backup/restore, profile isolation, repository
boundaries, widget isolation, and regression gates are in place. The consolidated unit
suite contains 253 passing tests.

### Step 02 — Adult authentication

**Status:** Complete for development. Optional Sign in with Apple, Supabase session
storage, stable Tenora identities, local-profile association, and sign-out/relaunch
behavior have passed automated and signed-device verification. Personal data remains
local and usable without an account.

### Step 03 — Household creation and invitations

**Status:** Implementation complete; signed-device gate pending. The development database
supports household creation plus expiring, single-use adult invitations with create,
preview, accept, and revoke commands. Adult membership roles, an immutable audit trail,
and private-by-default RLS boundaries are enforced. The iOS app now supports creating a
household, viewing adult members, sharing and revoking invitations, joining by code, and
opening `tenora://household/invite/<token>` links. All 140 unit tests and the focused
Settings UI test pass. Invitation acceptance now requires a household-visible preferred
name so members are identifiable. Before shared-record permission work begins, two authenticated
adults must complete the end-to-end invitation lifecycle on signed builds and confirm
personal data remains private.

### Step 04 — Household permissions

**Status:** Implemented for the currently defined adult-collaboration scope; signed-device and production-operation gates remain. The first isolated
membership-permissions slice allows an adult or administrator to leave while preserving
the household and its history. A sole remaining owner can close the household without
deleting its membership, invitation, or audit history; closure is blocked while another
adult remains active. Consensual ownership transfer is implemented: one owner may request
transfer to one named active adult or admin, the recipient must accept within seven days,
and the former owner becomes an adult member. The owner can cancel and the recipient can
decline; only those two adults can see the pending request.
The first shared-record authorization boundary is also implemented: household tasks,
routines, and their history are visible and mutable only to active members, while
existing personal tasks and habits remain local-only and structurally separate. The iOS
household screens support explicitly shared task creation, assignment,
completion/reopen, refresh, soft removal, full detail editing, named immutable activity,
append-only comments, and private per-adult “keep in front” choices. Household routines support weekday schedules, assignment,
dated completion/reopen, pause/resume, soft archive, full detail editing, and complete
paginated named completion history. Optimistic version checks protect task and routine
definition changes. Realtime
delivery, durable offline mutations, and full conflict resolution remain gated until the
signed-device household lifecycle check is complete.

### Step 05 — Parent-managed child profiles

**Status:** Not started. Children will be represented as parent-managed household
profiles, not independent authenticated adult accounts. The model and consent rules will
be designed only after adult permissions pass their security gate.

## Supporting technical workstreams

The detailed phases below are engineering workstreams that support the five product
steps; they are not additional user-facing roadmap stages. Private sync is now a
consent-based and must not blur the separate household identity boundary.

**Rule:** Do not enable realtime or offline household task synchronization until the Step
03 membership lifecycle and Step 04 authorization gates pass.

## Delivery principles

- Additive and reversible migrations.
- Personal/offline mode remains functional at every phase.
- Existing data is private by default.
- Server authorization is tested independently of client UI.
- Each phase has a feature flag, migration telemetry, and rollback plan.
- Legacy gamification data is preserved even though the current UI is practical and non-gamified.

## Phase 0 — Audit and architecture

**Status:** Complete in documentation; no product implementation performed.

### Deliverables

- Repository and feature inventory.
- Current and target architecture.
- Backend decision and alternatives.
- Data classification and privacy boundary.
- Migration strategy and technical risk register.
- Build/test baseline.

### Exit criteria

- Product owner reviews [PROJECT_BRIEF.md](PROJECT_BRIEF.md).
- Proposed decisions in [DECISIONS.md](DECISIONS.md) are accepted or amended.
- First household release scope is frozen.

## Phase 1 — Make current data safe to evolve

**User-visible household features:** None.

**Status (October 21, 2026):** Complete for the initial pre-release rollout. The versioned
schema, complete backup/restore, safe startup recovery, legacy-store test, preservation
tests, and full automated suite are green. The product owner explicitly waived historical
fixture capture and a physical-device restore drill because current development data may
be discarded before the first release. The existing inferred
`[String]` tag warning remains intentionally unchanged in V1; changing its transformer
altered the schema hash and failed the old-store compatibility gate. Move that field only
in an explicit V2 migration after the first public release establishes persistent user data.

### Work

1. [x] Define the current models as `TenoraSchemaV1` with an explicit `SchemaMigrationPlan`.
2. [x] Confirm historical fixture requirement. Waived for the first release because development data may be discarded; fixture capture becomes mandatory after public release.
3. Add upgrade tests for empty, typical, large, and legacy-game datasets.
4. [ ] Replace or explicitly migrate the `[String]` tags persistence representation that produces the Core Data warning. Deferred to V2 after a compatibility attempt proved unsafe.
5. [x] Version the export format and include every Tenora-owned data source:
   - all five SwiftData entities;
   - transitions;
   - focus and recovery state;
   - working schedule and all attention/calendar/reminder preferences;
   - legacy player progress and unlocks;
   - migration metadata and checksums.
6. [x] Add import/restore staging in an isolated store, checksum and relationship validation, a pre-restore recovery backup, and a transaction-scoped live replacement.
7. [x] Replace ordinary persistent-store startup failure with a non-destructive recovery screen and temporary in-memory store.
8. [x] Repair the calendar settings UI-test assertion with a stable accessibility identifier and make the full suite green.

### Tests

- Old-store open and migrate.
- Export/import round trip with semantic equality.
- Interrupted migration and retry. *(Mandatory for the first post-release schema change.)*
- Corrupt export rejection without touching live data.
- Orphan completion detection.
- Legacy progression/unlock preservation.

### Exit criteria

- 100% of fixture IDs and required fields survive migration.
- Export/import restores every documented local data source.
- Device build, 96 unit tests, and all 9 UI tests pass. The pre-existing inferred-array warning is accepted only for V1 compatibility and has a mandatory V2 migration task.
- [x] Physical-device historical-data drill waived for the initial release by explicit product decision. A clean-install device smoke test replaces it.

## Phase 2 — Refactor persistence boundaries

**User-visible household features:** None.

**Status (October 21, 2026):** Implemented. The app now uses profile-scoped repository
boundaries for tasks, habits, completions, transitions, settings, focus state, local
stores, notification queues, and widget snapshots. A durable file-backed mutation outbox
is present but deliberately has no network consumer. Legacy offline settings continue to
be copied and mirrored for one compatibility release.

### Work

1. [x] Add repository protocols for habits, completions, settings, transitions, and profile state, matching the existing task repository boundary.
2. [x] Stop allowing presentation stores to know SwiftData details directly.
3. [x] Introduce an account/profile namespace for local records and App Group widget snapshots.
4. [x] Add a durable local outbox type without transmitting data yet.
5. [x] Centralize all Tenora-owned `UserDefaults` keys in a versioned settings repository.
6. [x] Keep compatibility reads for legacy keys through at least one stable release.

### Exit criteria

- [x] Existing UI behavior is unchanged.
- [x] Repository contracts and existing store tests cover each local record family.
- [x] Active-profile widget tests prove that another profile's task/focus snapshot is not read.

## Phase 3 — Cloud and identity foundation

**User-visible household features:** Optional Tenora account only.

**Status (October 22, 2026):** Complete for the development-foundation scope. The optional iOS account state machine,
native Sign in with Apple client, Keychain-backed Supabase session, stable application-user
mapping migration, minimal account tables/RLS, explicit local-profile association,
privacy-locked account switching, settings UI, and local tests are implemented. No local
productivity data is transmitted. The development project is configured, both identity
migrations are live, RLS checks pass, security advisors are clean, and the Apple lifecycle
passed on a signed device. Staging/production, deletion/export, monitoring, backups, and
privacy-disclosure updates remain mandatory public-cloud release gates.

### Work

1. [~] Provision separate development/staging/production managed PostgreSQL projects. Development is live; staging and production remain.
2. [x] Add Tenora users and provider identity mappings. Both migrations are applied and verified in development.
3. [x] Implement native Sign in with Apple and retain offline use. Email link remains intentionally deferred pending delivery/support decisions.
4. Define normalized tables, constraints, migrations, RLS, audit events, and restricted server roles.
5. Build the command API for sensitive operations instead of exposing service credentials to iOS.
6. Add session revocation, account deletion/export, rate limiting, monitoring, backups, and secret rotation procedures.
7. Update privacy policy, App Store privacy disclosures, and privacy manifests before any cloud collection flag is enabled.
8. Keep Agent Bridge data and scopes separate.

### Security tests

- Anonymous, cross-user, and cross-household reads/writes fail.
- Owners/admins cannot read another adult's personal records.
- UPDATE cannot change owner/scope/household outside policy.
- Revoked memberships fail with fresh and stale sessions on sensitive routes.
- No server secret exists in app artifacts or logs.
- Database backup and point-in-time recovery drill.

### Exit criteria

- Threat model reviewed.
- RLS and API integration tests run in CI against an ephemeral/staging database.
- Production is not enabled until security advisors/checks are clean or exceptions documented.

## Phase 4 — Private personal sync pilot

**User-visible household features:** Multi-device private backup/sync for opted-in accounts.

**Status (December 16, 2026):** Production setup implementation complete; physical multi-device acceptance pending. The local safety foundation, isolated server
contract, automatic starting-copy decision, enabled iOS transport contract, atomic local
acknowledgement application, durable inbound cursor, fake-driven coordinator, canonical
first-copy stager, transactional inbound SwiftData applier, and resumable multi-batch
first-upload session are complete. Choosing an existing cloud copy now also has a
separately confirmed, backup-gated, crash-recoverable local replacement foundation:
ongoing synchronized edits now use ordered per-record compaction, durable upload claims,
and acknowledgement-driven version rebasing.
The deterministic proof matrix now covers response loss after server commit, idempotent
retry, duplicate delivery, interruption recovery, restore checkpoint invalidation,
account/profile isolation, conflicts, and two-device convergence. This closes the local
client-foundation proof, not the signed-device or production rollout gates.
The production lifecycle now schedules the proven coordinator after explicit consent and
presents content-free status/recovery state. Existing-cloud replacement requires a separate
destructive confirmation only when local records exist. A completed replacement establishes the second device's cursor
boundary for later incremental reconciliation; automatic foreground sync cannot perform
the replacement.
SwiftData V2 adds a private metadata sidecar, existing records are inventoried as personal
and local-only, local task/habit changes maintain metadata and tombstones, conflict rules
are explicit, and independent read/write kill switches remain available for rollback. Supabase has
owner-derived private record state, durable receipts, cursor changes, and a content-free
inventory. Setup/read/write are enabled in production builds, but sign-in alone sends
nothing. The user enables sync with one action; the verified backup and cloud inspection run
automatically, and Tenora asks for a source decision only when both copies contain data.

### Work

1. [x] Add additive sync metadata to SwiftData V2 without changing V1 content models.
2. [x] Backfill existing SwiftData records as personal/private and local-only.
3. [x] Transactional local journal, stable idempotency keys, base-version fields,
   tombstones, retry/backoff, blocked state, Phase 2 queue migration, rollback on staging
   failure, and persistent restart recovery.
4. [x] Add a verified, profile-scoped pre-upload backup and a visible content-free
   migration report. The preparation path has no network dependency and cannot enable sync.
5. [x] Reconcile counts and hashes before changing cloud/local source-of-truth behavior.
   The evidence-bound choice refuses implicit merge or overwrite and is persisted per local
   profile; the completed UI is available to signed-in beta users.
6. [x] Implement server batching, acknowledgements, cursor download, and server-version
   application. The bounded/idempotent server, typed transport, atomic acknowledgement
   application, cursor persistence, page validation, retry scheduling, and fake-driven
   coordinator are implemented. Canonical first-copy staging and real inbound content
   application now cover all five record families and tombstones. Durable multi-batch
   first upload is implemented with an exact snapshot boundary. Explicit local replacement
   for “use cloud” is implemented behind a separate confirmation. Repeated post-sync edits
   compact only while unsent, serialize per record once attempted, and rebase from applied
   acknowledgements while retaining independent emergency gates.
7. [x] Implement account-linking decisions when a signed-in cloud account and device both contain data. Tenora blocks automatic combination and requires an evidence-bound starting-copy choice.
8. [x] Add lifecycle wiring and content-free status/recovery UX.
9. [x] Connect existing-cloud adoption to a separate destructive confirmation
   and continue incremental sync from its durable completion checkpoint.
10. [x] Add a Debug-only, content-free signed-device validation checklist without changing
    any production gate.
11. [x] Add a portable, content-free validation report for the signed-device rollout gate.
12. [x] Limit default scope to task/habit records. Saved, device settings, working hours,
    transition/focus state, and calendar events remain local; task notes travel with tasks.

### Tests

- [x] First upload, retry, interrupted upload, duplicate mutation, and reinstallation restore.
- [x] Two devices create and update different records and converge through cursor replay.
- [x] Version conflict and deletion/edit conflict remain visible rather than merging.
- [x] Account switch checkpoints remain profile/account isolated; restore invalidates the
  replaced profile without touching another profile.
- [x] Offline edits retain ordered durable mutations until reconnection.
- [ ] Repeat the matrix on two signed devices against the development service before beta.

### Exit criteria

- No silent loss or duplication in automated and beta reconciliation reports.
- Cloud kill switch returns users to usable local state.
- Support can diagnose sync state without reading private content.

## Phase 5 — Household identity and membership

**User-visible household features:** Create/join a household and manage adult members.

**Product-roadmap mapping:** Step 03. The relational foundation, creation boundary, and
invitation lifecycle and iOS create/join flows are implemented in development; the
two-adult signed-device verification remains.

### Work

1. Household creation.
2. Expiring, single-use adult invitations.
3. Owner/admin/adult roles.
4. Membership acceptance, revocation, leaving, and ownership transfer. *(Leaving and
   consensual ownership transfer are implemented.)*
5. Safe household closure. *(Implemented for a sole remaining owner; closure retains
   history and revokes unused invitations.)*
6. Clear household/privacy onboarding.
7. Audit trail for membership and role changes.
8. Recovery paths for expired/revoked invites and last-owner departure.

### Exit criteria

- Membership lifecycle and authorization tests pass.
- A household admin cannot access another adult's private data.
- Revocation removes realtime, API, and subsequent sync access.

## Phase 6 — Shared household tasks and routines

**User-visible household features:** First collaborative value release.

**Foundation status:** The shared-task and household-routine schemas, actor/version
history, explicit Data API grants, membership RLS, assignment validation, revocation
tests, and initial iOS screens are implemented. Personal tasks and habits remain separate;
no personal-to-household upload path is enabled.

### Work

1. Explicit personal/household scope picker with plain-language visibility.
2. Shared task/list/routine creation. *(Tasks and weekday-based routines implemented;
   shared lists remain future work.)*
3. Assignee, creator, completion actor, and activity history. *(Implemented for tasks;
   routines include assignee, creator, dated completion actor, and complete history.)*
4. Remote change reconciliation and APNs notifications.
5. [x] Per-member “keep in front” state for shared tasks so one adult's attention choice
   does not affect or become visible to another. Broader shared-task focus integration
   remains gated on sync and redaction work.
6. Intentional personal-to-household move/copy flow.
7. Household-aware widgets and deep links with redaction and account namespace.
8. Conflict UI and recovery for deleted/edited shared work.

### Exit criteria

- Two adults can work offline, reconnect, and converge without losing completed work.
- Visibility is clear on every create/edit/detail surface.
- Existing ADHD workflows operate on both personal and shared tasks without sharing private attention state.

## Phase 7 — Privacy-safe household scheduling

**User-visible household features:** Find workable household time without exposing calendar contents.

### Work

1. Opt-in derived busy/free blocks with expiration.
2. Per-member availability sharing controls.
3. Household availability view and shared task placement suggestions.
4. No event title, notes, attendees, calendar name, or source identifier by default.
5. Clear revocation and deletion when availability sharing is disabled.

### Exit criteria

- Turning off sharing removes server availability within the documented window.
- Other members cannot recover source event details.
- Time-zone, DST, overnight work, and travel cases are tested.

## Phase 8 — Hardening and staged rollout

### Work

1. Internal, small beta, expanded beta, then staged production gates.
2. Migration success, reconciliation, authorization denial, crash, and sync-latency metrics without private content.
3. Accessibility and localization audit.
4. Restore, region outage, auth outage, push failure, and database recovery drills.
5. Support/admin tools with audited, least-privilege access.
6. Data retention and account/household deletion verification.
7. Independent security review before broad rollout.

### Exit criteria

- Release checklist and incident runbooks approved.
- Migration rollback drill completed.
- Full tests green across oldest supported iOS, current iOS, and representative devices.

## Phase 9 — Financial discovery and gated implementation

**Do not begin until Phases 3–8 meet their security/reliability gates.**

### Discovery

- Define whether Tenora needs bill reminders, shared budgets, account aggregation, or money movement; these have very different obligations.
- Complete legal, privacy, security, support, and provider reviews.
- Define adult consent and visibility rules for joint versus individual accounts.
- Decide retention, deletion, export, dispute, and incident procedures.

### Technical foundation

- Separate restricted database schema/service and roles.
- Server-created short-lived provider link tokens.
- Encrypted provider access tokens in a managed secret/KMS boundary.
- Signed webhook verification and idempotent event processing.
- Append-only ledger/audit events where appropriate.
- Step-up authentication for sensitive actions.
- No raw credentials or service secrets on device.

## Product backlog — Unscheduled follow-on capabilities

These ideas are approved for future product discovery but are not inserted into the
current Step 03–05 delivery order. They must not delay household permissions or weaken
the personal-versus-household privacy boundary.

### Low-friction text capture

**Goal:** Let a user send Tenora a text message whenever opening the app would add too
much friction. The message lands in that adult's private Inbox by default, where Tenora
can later help turn it into a task, reminder, note, or intentionally shared household
item.

**Backlog requirements:**

- Assign or securely route an inbound number only after the signed-in adult verifies
  ownership of their phone number.
- Treat every incoming message as personal/private unless the sender deliberately moves
  it into the household.
- Accept short text, links, and optionally images without requiring tags or folders.
- Acknowledge successful capture quickly and provide a safe recovery path for delivery
  failures, unknown senders, duplicates, and delayed carrier delivery.
- Keep automated classification reversible; preserve the original capture and never
  silently schedule, share, or delete it.
- Add rate limits, abuse prevention, retention/deletion controls, provider webhook
  verification, idempotency, audit events, and required SMS consent/opt-out handling.
- Evaluate cost and reliability before choosing a messaging provider or promising the
  feature in a release.

**Dependencies:** Stable authenticated identity, private cloud sync, secure inbound
command processing, and production-ready account deletion/export. Household permissions
must already prevent a text capture from becoming visible to another adult by accident.

### Companion web interface

**Goal:** Give users a responsive browser experience for capture, review, planning, and
household coordination when a keyboard or larger screen is more convenient.

**Backlog requirements:**

- Use the same Tenora account, record identifiers, authorization rules, and audit trail as
  the iOS app; the browser must never become a second source of permission logic.
- Start with capture and review, then add personal tasks/habits and household features
  only as their corresponding sync and permission phases are production-ready.
- Make personal versus household visibility explicit on every create, edit, and detail
  surface.
- Use publishable browser credentials only. Keep server secrets outside the client and
  enforce ownership and household membership at the database/API boundary.
- Protect sessions against common browser threats, support sign-out and session
  revocation, and avoid caching private content on shared computers.
- Meet the same accessibility, export/deletion, privacy disclosure, telemetry, conflict,
  and offline-failure standards as the iOS experience.
- Preserve useful offline iOS behavior when the web service or account system is
  unavailable.

**Dependencies:** Private sync and conflict handling, Step 04 household authorization,
production authentication operations, and a security review of the selected web stack.

## Cross-phase quality gates

Every implementation phase must include:

- a migration/rollback note;
- data classification review;
- unit, integration, UI, and authorization tests appropriate to the change;
- privacy disclosure review;
- accessibility labels for new UI;
- telemetry that excludes titles, notes, calendar content, and financial content;
- documented support behavior for offline, expired session, revoked membership, and partial failure.
