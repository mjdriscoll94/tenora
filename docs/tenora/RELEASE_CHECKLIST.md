# Tenora 1.0.0 Build 8 — Integration Release Checklist

**Candidate date:** December 16, 2026  
**Candidate branch:** `codex/tenora-integration`  
**Cloud posture:** optional authentication and household development services; private
personal sync disabled in every Release build

## Automated gates

- [x] Consolidate all current personal, Saved, household, and sync-validation commits.
- [x] Confirm no unresolved merge markers or malformed patch whitespace.
- [x] Run 248 iOS unit tests with zero failures.
- [x] Run the complete 23-test UI suite with zero failures after the isolated persistence fix.
- [x] Build the unsigned generic-device Release configuration.
- [x] Confirm app and extensions report marketing version 1.0.0 and build 8.

Unit result bundle:
`/tmp/TenoraBuild8/Logs/Test/Test-Tenora-2026.12.16_14-52-47--0600.xcresult`

UI result bundle:
`/tmp/TenoraBuild8/Logs/Test/Test-Tenora-2026.12.16_14-57-33--0600.xcresult`

Release product:
`/tmp/TenoraBuild8Release/Build/Products/Release-iphoneos/Tenora.app`

## Signed-device gates

- [ ] Two different adults: create household, invite, preview, accept with a required
  name, revoke a second invitation, and confirm outsider access remains denied.
- [ ] Ownership: request, cancel, decline, accept, and verify the former owner becomes an
  adult member; verify one-week expiry and the single-pending-transfer rule.
- [ ] Membership: leave as a non-owner; close only when the owner is the sole active
  adult; verify historical shared records are preserved according to policy.
- [ ] Personal privacy: confirm neither adult can see the other's Today, Inbox, Saved,
  habits, capacity, working hours, calendar titles, or private attention choices.
- [ ] Same account on two devices: opt into the development pilot, complete first upload,
  adopt the remote dataset, edit independently, reconnect, and verify convergence with no
  duplication or loss.
- [ ] Calendar, reminders, widgets, Siri Shortcuts, VoiceOver, and large Dynamic Type on a
  physical iPhone.

## Production cloud gates

- [ ] Provision separate staging and production Supabase projects.
- [ ] Re-run migrations and adversarial RLS tests against staging, then production.
- [ ] Configure monitoring, backups/PITR, rate limits, secret rotation, and incident/support
  ownership.
- [ ] Complete cloud export/deletion behavior and verify revoked sessions lose access.
- [ ] Update privacy policy, App Store privacy disclosures, and customer-facing consent
  before enabling any production data collection.

## Release decision

Build 8 may be used for internal integration testing after the automated gates pass. It
must not enable private personal sync or be promoted as production-ready household cloud
collaboration until every applicable signed-device and production cloud gate is checked.
