# Tenora 1.0.0 Build 8 — Internal Beta Release Checklist

**Candidate date:** December 16, 2026

**Candidate branch:** `main`

**Distribution:** iPhone, iPad, and universal Mac Catalyst

**Cloud posture:** authentication and household services are live; personal task, habit,
and check-in sync is available only after explicit user opt-in

## Automated gates

- [x] Confirm no unresolved merge markers or malformed patch whitespace.
- [x] Run all 253 iOS unit tests with zero failures.
- [x] Run all 23 active iPhone UI scenarios with zero failures; 7 platform-specific
  scenarios are skipped on iPhone by design.
- [x] Build the unsigned generic-device iOS Release configuration.
- [x] Build the unsigned universal Mac Catalyst Release configuration.
- [x] Confirm the app and extensions report marketing version 1.0.0 and build 8.
- [x] Confirm the Mac app, widget, and share extension all carry App Sandbox entitlements.

Evidence:

- Unit result bundle: `/tmp/TenoraBuild8DebugGate-Unit.xcresult`
- UI result bundle:
  `/tmp/TenoraBuild8DebugGate/Logs/Test/Test-Tenora-2026.12.16_18-54-17--0600.xcresult`
- Signed iOS archive: `/tmp/Tenora-1.0.0-8-iOS.xcarchive`
- Signed universal Mac archive: `/tmp/Tenora-1.0.0-8-Mac-Sandboxed.xcarchive`

## App Store Connect distribution

- [x] Upload signed iPhone/iPad build 8 to App Store Connect.
- [x] Upload signed universal Mac Catalyst build 8 to App Store Connect.
- [x] Preserve build number 8 during export and use automatic App Store Connect signing.
- [x] Declare that the app does not use non-exempt encryption.
- [ ] Wait for both uploads to finish processing in App Store Connect.
- [ ] Add build 8 to the intended internal TestFlight group if it is not distributed
  automatically.
- [ ] Complete the TestFlight acceptance matrix below before external testing or review.

Both uploads were accepted by App Store Connect on December 16, 2026 and reported
`Upload succeeded`; they were still processing when this checklist was recorded. Xcode
also reported that uploads made after April 2027 must use the iOS 27 SDK or later.

## Supabase preflight

- [x] Restore/wake the connected project after free-tier hibernation.
- [x] Confirm the live Auth health endpoint responds successfully.
- [x] Confirm a direct read-only SQL query succeeds against the production database.
- [x] Run the Supabase security, performance, and health advisors.
- [ ] Decide whether password sign-in will be offered. If so, enable leaked-password
  protection before public launch; Apple sign-in is the current app path.
- [ ] Review the 15 advisor notices for authenticated `SECURITY DEFINER` RPCs and record
  that each callable function is an intentional API boundary with internal authorization.

The advisor completed all three check categories. It reported no critical issue. Its two
warning groups were disabled leaked-password protection and the intentionally callable
household/personal-sync RPC functions. Those warnings should be resolved or explicitly
accepted before public release, but they do not block this internal beta.

## Signed-device acceptance matrix

- [ ] Two different adults: create a household, invite, preview, accept with a required
  name, revoke a second invitation, and confirm outsider access remains denied.
- [ ] Ownership: request, cancel, decline, accept, and verify the former owner becomes an
  adult member; verify one-week expiry and the single-pending-transfer rule.
- [ ] Membership: leave as a non-owner; close only when the owner is the sole active
  adult; verify historical shared records are preserved according to policy.
- [ ] Personal privacy: confirm neither adult can see the other's Today, Inbox, Saved,
  habits, capacity, working hours, calendar titles, or private attention choices.
- [ ] Same account on iPhone and iPad or Mac: enable Personal Sync, seed the first device,
  adopt the cloud copy on the second device, edit from both devices, reconnect, and verify
  convergence without duplication or loss.
- [ ] Turn off Personal Sync on one device and confirm its cloud copy and other device
  remain intact.
- [ ] Calendar, reminders, widgets, Siri Shortcuts, VoiceOver, and large Dynamic Type on a
  physical iPhone.
- [ ] iPad rotation, Split View, Stage Manager, pointer, and external-keyboard shortcuts.
- [ ] Mac sidebar navigation, Command-N task capture, Command-Shift-N Saved capture,
  Command-comma Settings, widgets, share extension, and calendar permission.

## Public-production gates

- [ ] Establish staging and production Supabase environments, or explicitly accept the
  single-project risk for the initial rollout.
- [ ] Re-run migrations and adversarial RLS tests against the production candidate.
- [ ] Configure monitoring, backups/PITR, rate limits, secret rotation, and incident/support
  ownership.
- [ ] Complete cloud export/deletion behavior and verify revoked sessions lose access.
- [ ] Update the privacy policy, App Store privacy disclosures, support URL, screenshots,
  age rating, and customer-facing sync consent copy.
- [ ] Complete App Review notes for Apple sign-in, household invitations, calendar access,
  notifications, widgets, and opt-in personal sync.

## Release decision

Build 8 is uploaded and suitable for internal TestFlight testing. It is not yet cleared for
external TestFlight or public App Store release. Promotion requires the applicable signed-
device acceptance checks and public-production gates above.
