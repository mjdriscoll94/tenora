# Habit deletion and date navigation

Date: December 2, 2026

## Behavior

- Swipe left on a habit in Today/Selected day or All habits, then choose Delete. Full-swipe deletion is disabled.
- A native alert names the habit and explains that its check-in history is permanently removed. Cancel preserves the habit and history.
- The habit detail toolbar also offers deletion through Habit options; the existing bottom management controls remain.
- The persistent repository removes the habit and associated check-ins in one transaction, including local deletion metadata and any queued mutations. A failed transaction rolls back both. Successful changes refresh the existing widget/reminder publication path.
- Both date arrows navigate by one calendar day. Today returns from either past or future dates. The controls keep stable positions and use explicit button styles within the native list.
- Future days and week-strip days can be browsed. Future check-ins are disabled in the interface and rejected by the store. Planned-day copy explains when check-ins become available.
- At accessibility text sizes, the date heading sits above the controls and the redundant progress ring is hidden. Existing semantic colors and Tenora card styling are retained.

## Verification

Targeted checks cover deletion/history persistence, rollback on transaction failure, preservation of other habits and their history, widget snapshot refresh, future-date check-in rejection, calendar scheduling, and repository/outbox behavior.

UI checks cover swipe/cancel/confirm, deletion from the detail menu, the last-habit empty state, forward/backward day navigation, return to Today across weeks, existing past-day check-ins, and date controls at the largest text size in dark mode.

- Final gate: 27 unit tests and 4 UI tests passed, zero failures, on iPhone 17 Pro Max / iOS 26.5.
- Result bundle: `/tmp/TenoraHabitVerified.xcresult`. Log: `/tmp/tenora-habit-verified.log`.
- Reviewed normal/light styling, deletion confirmation, and largest-text dark date controls. Confirmed the accessibility layout correction; final screenshots are under `work/verification/habit-*.png`.
- The prior development checks identified and corrected the iOS 26 confirmation popover cancellation affordance and a UI test query that matched both the menu and bottom Delete buttons. The final gate above passes the complete flows.

## Release

- Tenora 1.0.0 (5).
- Signed archive: `build/Tenora-5.xcarchive`. Archive log: `/tmp/tenora-habits-5-archive.log`.
- Verified signatures and App Groups for the app, share extension, and widget extension; all have matching version 1.0.0 (5).
- Both capture intents, four Siri phrase templates, and compiled language assets remain present.
- Upload log: `/tmp/tenora-habits-5-upload.log`.

- Upload succeeded December 2, 2026. Apple accepted build 5 and reported “Uploaded package is processing.” Availability in TestFlight awaits Apple processing.
