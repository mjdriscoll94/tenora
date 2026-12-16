# Tenora Private Personal Sync

**Status:** Production-beta setup, cloud reads, and cloud writes are enabled behind
sign-in, a verified local safety backup, and an explicit starting-copy decision.

## What exists now

- SwiftData V2 adds a sidecar record for sync metadata without changing the V1 content models.
- Existing tasks, habits, completions, retained progress, and retained unlocks are inventoried idempotently.
- Every inventoried record begins as personal and local-only.
- Cloud owner, household, server-version, and acknowledgement fields begin empty.
- Local task/habit changes refresh metadata; local deletes retain a tombstone.
- Task/habit content, metadata, and mutation envelopes commit in one SwiftData save.
- Nontransactional queues cannot be used for task/habit staging. A staging or save failure
  rolls back the pending content, metadata, and journal changes together.
- Mutation IDs are stable idempotency keys; envelopes retain base server version, attempt
  count, retry time, blocked state, and a non-content failure code.
- The prior file queue migrates into the transactional journal idempotently and is only
  cleared after all inserts succeed.
- Persistent-store restart coverage proves that content, idempotency keys, retry counts,
  failure codes, and the next-attempt schedule recover together.
- Support-facing inventory contains counts and states, never titles, notes, or habit names.
- A mandatory preparation service creates and reopens a complete profile-scoped safety
  backup before producing a versioned reconciliation report.
- The report contains counts and stable SHA-256 fingerprints for content IDs, content,
  metadata, transitions, and the local mutation journal. It contains no raw IDs, profile
  IDs, titles, notes, habit names, calendar content, or mutation payloads.
- Missing metadata, live orphan metadata, wrong-profile ownership, non-personal scope,
  malformed bookkeeping, and duplicate content identifiers block readiness. The backup is
  retained even when the report is not ready.
- Data & Privacy shows the latest report and can refresh the local safety artifacts. Local
  deletion removes them; restore invalidates them.
- Mutable version mismatches and edits after a remote deletion are explicit conflicts. Habit completions are immutable events deduplicated by UUID.
- Supabase now has separate owner-scoped current-state, cursor-log, and durable mutation-receipt tables for personal records.
- Raw sync tables have no mobile-role grants. Authenticated RPCs derive the Tenora owner from the session and never accept an owner ID.
- Batches are limited to 100 mutations and 5 MiB, payloads to 512 KiB, and every valid mutation ID receives a durable applied, conflict, or rejected acknowledgement.
- Reusing the same mutation ID with the same canonical request returns the original acknowledgement without another write. Reusing it for different input is rejected.
- Deletes retain content-free tombstones. Cursor reads return only the caller's current state, while the inventory endpoint returns counts and a SHA-256 fingerprint without record IDs or content.
- The iOS Supabase adapter has typed contracts for content-free inventory, bounded batch acknowledgement, and cursor pages. The production lifecycle invokes them only after explicit setup.
- A profile-isolated bootstrap choice records one of three explicit states: stay device-only, seed an empty cloud copy from this device, or use an existing nonempty cloud copy.
- Cloud choices require a signed-in account, a ready local safety backup, and a fresh server inventory. They are bound to the exact account, preparation ID, backup digest, server fingerprint, and high-water revision.
- Tenora refuses to seed a nonempty cloud copy and refuses to choose a nonexistent cloud copy. There is no automatic merge choice.
- Refreshing safety evidence, restoring a backup, or deleting local data invalidates the saved bootstrap choice.
- A profile/account-bound inbound cursor is durable, rejects corrupt or regressing state,
  and advances only after an injected idempotent content applier returns successfully.
- A local acknowledgement applier validates the entire batch identity, mutation set,
  record identities, schema, and status fields before one SwiftData save. Applied
  mutations leave the journal, while conflicts and rejections remain blocked and visible.
- A deterministic reconciliation coordinator handles upload, retry, acknowledgement,
  inbound-page validation, and cursor advancement. The production app constructs it only
  after account, backup, and starting-copy checks pass.
- A canonical first-copy stager creates one durable base-version-zero mutation for each
  live record or tombstone across all five entities. It replaces older journal entries
  subsumed by that exact backed-up copy, preserves unrelated transition work, and reuses
  deterministic mutation IDs when the same preparation is staged again.
- The real inbound SwiftData applier decodes and applies a complete page in one transaction.
  It is replay-safe and refuses pending local work, local-only content, wrong-account
  metadata, identity mismatch, and changed immutable records rather than merging silently.
- A durable bootstrap session records only opaque snapshot mutation IDs and content-free
  progress. It resumes first upload across 100-record batches after restart, ignores the
  now-nonempty cloud inventory created by its own earlier batches, and leaves unrelated or
  post-snapshot journal entries untouched.
- Bootstrap completes only after every snapshot mutation is confirmed and the final valid
  cursor page is applied. Blocked snapshot mutations stop the session instead of being
  silently skipped.
- Choosing an existing cloud copy requires a second, short-lived confirmation after the
  evidence-bound choice. Tenora reopens and verifies the exact safety backup, rechecks the
  selected cloud inventory, downloads and validates the complete fingerprint in an
  isolated store, then replaces only personal sync record families in one SwiftData
  transaction. Preferences and transition-plan work remain local and untouched.
- A content-free replacement checkpoint is saved before the live transaction and before
  cursor advancement. Restart can distinguish an untouched original copy from an already
  applied cloud copy, while a changed local or cloud copy stops for a fresh decision.
- Repeated edits to an acknowledged record compact only when the superseded envelope is
  provably unsent. Claimed or attempted envelopes keep their idempotency key and payload;
  later edits wait as ordered successors.
- The coordinator durably leases no more than the oldest ready mutation per record.
  Restart recovers abandoned leases with the same mutation ID, and a delayed predecessor
  prevents its successor from jumping ahead.
- Applied acknowledgements advance metadata and rebase a waiting successor in one local
  save. Conflicts, rejections, and edits queued behind an applied deletion remain blocked
  and visible instead of being silently discarded or recreated.
- A lifecycle store executes the proven coordinator in signed beta and production builds
  only after consent-based setup. It runs when the app becomes active, when the signed-in
  account changes, shortly after local task/habit changes, every 60 seconds while the app
  remains active, or when the user chooses Sync now. Status exposes only counts,
  checkpoints, retry times, and completion times.
- The lifecycle reopens the exact safety backup, refreshes cloud inventory,
  revalidates the account/evidence-bound starting-copy choice, and runs bounded upload and
  cursor reconciliation. Inbound changes reload the local task and habit stores.
- The existing-cloud replacement path is available only after its separate destructive
  confirmation. The foreground lifecycle never chooses or performs replacement automatically.
- Once replacement completes, its durable checkpoint proves the second device's starting
  copy and later foreground runs continue from the saved cursor. A completed first-upload
  session similarly remains valid after its own upload makes the cloud nonempty.
- Each device can import the other device's content-free validation report. Tenora rejects
  unsupported files, duplicate device roles, incomplete checklists, invalid checkpoint
  progress, and reports that did not reach the same latest cloud revision. A successful
  comparison retains only the shared checkpoint in memory and does not import account IDs,
  record IDs, hashes, payloads, or user content.

## Safety gates

`personalSyncSetupEnabled`, `personalSyncReadEnabled`, and `personalSyncWriteEnabled` are
enabled for the signed beta. Signing in alone still uploads nothing: Tenora requires a
verified backup, a fresh cloud inventory, and the user's explicit choice to seed the first
copy or adopt an existing one. The Debug-only `-enable-development-personal-sync` argument
now exposes validation evidence controls only; it is not required for normal sync and must
not be added to a shared scheme or Release configuration.

## Completed write-gate requirements

1. [x] Create a complete pre-upload backup and show a content-free migration/reconciliation report.
2. [x] Add an evidence-bound explicit choice for device-only data, seeding an empty cloud copy, or using an existing cloud copy. Keep its UI disabled until coordinator testing.
3. [x] Add and adversarially test owner-derived personal-record RLS in the development Supabase environment.
4. [x] Implement bounded server batches, durable acknowledgements, tombstones, content-free inventory, and cursor downloads.
5. [x] Implement the disabled-by-default iOS transport, atomic acknowledgement
   application, durable cursor journal, and deterministic reconciliation coordinator.
   The coordinator is verified through injected fakes and has no production wiring.
6. [x] Generate the canonical first-copy journal and transactionally apply all five inbound
   record families and tombstones without implicit merge.
7. [x] Add durable multi-batch first-upload resumption with an exact snapshot boundary.
8. [x] Add a separately confirmed, backup-gated local replacement step for choosing an
   existing cloud copy.
9. [x] Add safe per-record compaction/version handling for repeated edits made after
   initial synchronization.
10. [x] Prove first upload, retries, interruption, duplicate delivery, conflicts,
    reinstall restore, account switching, and two-device convergence with the deterministic
    client/server proof harness. Live-device beta remains a separate rollout gate.
11. [x] Wire the proven coordinator into a lifecycle with content-free status and recovery UX.
12. [x] Wire existing-cloud adoption behind a second destructive confirmation,
    prove automatic sync cannot invoke it, and continue incremental sync after replacement.
13. [x] Keep Saved captures, settings, working hours, attention preferences, transition
    plans, focus state, and all calendar content outside personal sync. Task fields,
    including task notes, and habit/check-in data are included after explicit consent.

## Signed development test

In Xcode, edit each device's local Run scheme and add
`-enable-development-personal-sync` under Arguments Passed On Launch. Do not commit that
argument to the shared scheme.

1. On device A, create a fresh safety backup, sign in, verify the cloud is empty, choose
   this device as the starting copy, start the validation checklist as the first device,
   and use Sync now.
2. On device B, sign in to the same account, create its safety backup, refresh the cloud
   check, choose the existing cloud copy, start the checklist as the second device, then
   separately confirm replacement.
3. Verify both devices show the same content-free cloud checkpoint. Make independent
   offline edits, reconnect one device at a time, and verify convergence without silent
   loss, duplication, or replacement.
4. Exercise force-quit during upload/download, retry, conflict, account switching, and
   local backup recovery. Confirm recovery and convergence on each device's checklist.
   Export a validation report from each device.
5. On either device, choose **Compare another device's report** and import the other
   device's report. Confirm Tenora reports the same shared cloud checkpoint, visually
   compare the actual tasks and habits on both devices, then remove the local launch
   argument.

The checklist advances its first two items only from monotonic cloud checkpoints. The
last two checklist items remain manual because only the tester can compare physical devices
and confirm the interrupted operation recovered. Report comparison verifies role,
completion, and matching monotonic cloud checkpoints, but it does not claim that private
content matches. Stored evidence contains no account or record identifiers and no private
content. The exported JSON is narrower still: it omits the local run and profile identifiers
and contains only the role, timestamps, checkpoint revisions, and pass/fail flags.

This signed-device matrix remains required before public App Store rollout. TestFlight is
the controlled beta boundary for completing it.

## Rollback

Turning all three production gates off leaves the app fully local. The metadata sidecar is reconstructible
from the content models and does not alter them. Local content is not deleted after an
upload. Existing-cloud replacement remains separately confirmed and preserves the verified
pre-replacement backup. The server schema is additive and has no effect on local-only
accounts. Cursor state contains no record content
and is safe to clear; doing so causes idempotent replay from revision zero rather than
skipping changes.
