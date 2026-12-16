# Saved — Verification and TestFlight

Date: December 2, 2026
Release: Tenora 1.0.0, build 3
Scope: On-device Saved. Cloud assistance deferred.

## Automated results

- Unit gate: 222 tests passed, zero failures, on iPhone 16 Pro / iOS 18.3. Result bundle: `/tmp/TenoraSavedUnitGate.xcresult`.
- UI gate: 15 UI tests passed, zero UI failures, on iPhone 17 Pro Max / iOS 26.5. Result bundle: `/tmp/TenoraSavedReleaseGate.xcresult`. Its earlier unit phase recorded the subsequently fixed development-sync timestamp issue; the separate unit gate above verifies the final correction. No UI behavior changed with that correction.
- Fifteen Saved unit checks cover reopening, drafts, profile isolation, corrupt-index preservation, protected originals, backup/restore, malformed paths, share-packet idempotency, interrupted recordings, resurfacing boundaries, task-link retries, search, recurring dates, local OCR, expiry, and suggested-topic confirmation.
- Five Saved UI flows cover capture/task linking, draft retention without Inbox pollution, relaunch/search persistence, accessibility text size, and dark appearance. The ten existing attention-loop UI flows also pass.
- Property lists parse successfully. All six Share extension semantic color assets match the app's assets byte for byte.
- Actual screen captures were reviewed in a bounded inspection/fix/confirmation pass. The final screenshots are under `work/verification/`.

## Release packaging

- Signed archive: `build/TenoraSaved-3.xcarchive`.
- App bundle identifier: `com.tenora.app`.
- Widget bundle identifier: `com.tenora.app.widgets`.
- Share extension bundle identifier: `com.tenora.app.share`.
- Deployment target remains iOS 17.0 and iPhone only.
- All personal-sync production gates remain disabled; Saved does not require sign-in.
- TestFlight upload succeeded on December 2, 2026. Apple accepted Tenora 1.0.0 build 3 and reported that the uploaded package is processing. Upload log: `/tmp/tenora-saved-upload.log`.

## TestFlight device smoke check

1. Capture text, a link, a screenshot, and a voice thought. Close and relaunch; verify originals and drafts remain.
2. Share a Safari link, Notes text, and a Photos image through Save to Tenora; open Saved and verify one capture per save.
3. Try a supported on-device transcript and photo search. Deny microphone/speech permission and verify typed capture and originals remain usable.
4. Confirm, edit, repeat, and cancel capture reminders; verify notification opening from a cold launch and generic lock-screen copy.
5. Make a task, complete it, and verify the original capture remains. Preview any household copy before sharing.
6. Export/restore a backup with media, recover a soft-deleted capture, and verify permanent deletion after explicit confirmation.
7. Browse in light/dark appearance and large text, and check VoiceOver action labels on media and capture controls.

Microphone hardware, installed speech models, Apple notification delivery, and signed host-app extension behavior cannot be certified by the simulator checks alone.

## Siri discovery follow-up (December 2)

- A device report confirms Tenora appears under Apps in Shortcuts, while a spoken app-specific phrase returns an app-not-found response. Siri speech transcription and the installed TestFlight build are not yet confirmed, so the root cause remains unverified.
- The build 3 archive includes both discoverable capture intents, the two App Shortcuts, all four English phrase templates, and compiled Siri language assets for the app name Tenora.
- Added `TenoraShortcuts.updateAppShortcutParameters()` during app initialization, following Apple's App Intents sample. This refresh is included in the build 4 follow-up; build 3 does not contain it.
- Device workaround: create custom shortcuts with distinct names such as “Save my thought” and “Capture my task,” using the appropriate Tenora action with text set to Ask Each Time. Invoke those shortcut names through Siri, or assign one to the Action Button. Verify tapping each shortcut saves to the intended destination before testing voice invocation.
- Follow-up reference: https://developer.apple.com/documentation/appintents/acceleratingappinteractionswithappintents
- Follow-up Release device build passed; both capture intents and English Siri phrase assets were extracted and compiled successfully. Log: `/tmp/tenora-siri-build.log`. Spoken Siri routing still requires verification on the affected iPhone.

## Build 4 — Siri registration refresh

- Release version: Tenora 1.0.0 (4).
- Calls `TenoraShortcuts.updateAppShortcutParameters()` on launch so the system refreshes the existing task and Saved capture shortcuts.
- Both actions continue saving supplied text and opening Tenora; data handling remains on device.
- Scope since build 3: shortcut registration refresh and build-number increment. The 222-unit/15-UI-test baseline above remains applicable; the follow-up Release device build passed. Signed archive, app/extension signatures, matching version numbers, App Groups, both discoverable capture intents, all four English Siri phrase templates, and compiled language assets passed verification.
- After installing build 4, launch Tenora once and test both a tapped Shortcuts action and the spoken Siri phrases. The reported voice-routing failure is not yet reproduced or confirmed fixed.
- Signed archive: `build/Tenora-4.xcarchive`. Archive log: `/tmp/tenora-siri-4-archive.log`.
- TestFlight upload succeeded December 2, 2026. Apple accepted Tenora 1.0.0 build 4 and reported “Uploaded package is processing.” Upload log: `/tmp/tenora-siri-4-upload.log`. Availability in TestFlight is pending Apple processing.
