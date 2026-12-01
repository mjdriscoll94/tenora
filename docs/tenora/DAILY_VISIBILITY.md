# Daily visibility

Tenora’s personal attention loop is independent of optional household membership.
Capture should take one step by default; Today should offer a clear next action,
show intentionally pinned or returned items, and never present the entire backlog
as a demand. Turning off notifications must not make an idea disappear.

## Implemented on the existing Phase 4 foundation

- Capture still defaults to Inbox and title-only capture still takes one step.
  “Bring back” is a collapsed optional disclosure with Tomorrow, Next week, and
  Pick a date choices. Tomorrow means the next local calendar day; Next week is
  exactly seven local calendar days after capture. Pick a date accepts tomorrow
  or later. Every choice shows its actual weekday/date and returns at 9 a.m.
  local time, including across daylight-saving changes. It is a revisit, not a
  deadline. Existing title-only app intents continue to use the default behavior.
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

## Bring-back verification (November 30, 2026)

- All 151 iOS unit tests pass. Focused coverage validates local 9 a.m. anchoring,
  both daylight-saving transitions, rejection of today/past dates, persistence
  and reload, Today resurfacing, unchanged Shortcut capture, and widget selection.
- The Add-button UI regression passes through title entry, the optional disclosure,
  Next week selection, the explicit “not a due date” confirmation, save, and Inbox.
  The unchanged title-only and Keep today capture paths pass alongside it.
- The widget test uses a fresh profile-scoped snapshot and proves a chosen-date
  return appears when due without claiming calendar availability. WidgetKit controls
  refresh timing, and the existing 48-hour stale-snapshot safety remains intact.
- Automated UI testing runs with reminders disabled and triggers no permission prompt.
  Production reminder delivery remains behind the existing user opt-in.

## Verify, then continue

1. Personal-beta gates: on an iPhone, capture from the app and Siri, confirm
   Today and the Home Screen widget across the selected date, check reminders
   both off and on, and verify VoiceOver and large Dynamic Type. Then use the
   loop for a real week before adding more controls.
2. Household/cloud gates remain separate. Shared-task UI and sync wait for two
   signed adult devices to prove invite/revoke, isolation and authorization.
   Do not turn personal capture into household sharing.
