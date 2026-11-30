# Daily visibility

Tenora’s personal attention loop is independent of optional household membership.
Capture should take one step by default; Today should offer a clear next action,
show intentionally pinned or returned items, and never present the entire backlog
as a demand. Turning off notifications must not make an idea disappear.

## Implemented on the existing Phase 4 foundation

- Capture defaults to Inbox. Without adding any required fields, the same form
  can keep an item in front until local midnight or bring it back tomorrow at
  9 a.m. local time. Tomorrow is a revisit, not a deadline. Existing title-only
  app intents continue to use the default capture behavior.
- Explicit returns appear before the calendar horizon and do not depend on the
  user having a free time block. Today still offers a single next recommendation.
  It shows up to two resurfaced items by default, with a way to open the rest.
  A resurfaced item can be marked done, snoozed with Later, or sent to tomorrow
  morning without opening its editor.
- The existing widget can retain a current-day pin or show a due scheduled return
  even after its saved calendar snapshot expires. It labels this as “Keep in view”
  instead of implying current availability. No cached task is offered with a
  snapshot 48 hours or older, and stale calendar details are not shown. WidgetKit
  controls refresh timing, so this is not an alarm.
- No new permission requests, notifications, migrations, sync, or sharing defaults.
  Optional phone reminders still follow the existing delivery window and caps.
  All changes use the current local task persistence and profile-scoped widget.

## Verify, then continue

1. Run iOS unit and capture UI tests with the shared Tenora scheme. On an iPhone,
   capture from the app and Siri, check focus is retained, confirm the pin and
   next-morning return on Today and the Home Screen widget, and check with
   reminders both off and on. Verify VoiceOver and large Dynamic Type.
2. Once the loop is proven, test a real week of personal use before adding
   controls. Consider optional, configurable return days and Shortcuts
   routing only if Inbox, Today and Tomorrow do not cover common captures.
3. Keep the household roadmap intact. Shared-task UI and sync wait for two
   signed adult devices to prove invite/revoke, isolation and authorization.
   Do not turn personal capture into household sharing.
