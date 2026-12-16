# Tenora Saved — Design Brief

Date: December 2, 2026
Status: Confirmed by the product owner; implementation authorized December 2, 2026.
Scope: On-device iOS implementation and TestFlight build. Cloud assistance explicitly deferred by the product owner.

## Purpose

A useful dumping ground for any thought: save immediately, find it later, and choose whether to act. Saving never creates an obligation. Success means a person can save without organizing, retrieve a half-remembered item, and return to their previous activity without losing their place.

## Accepted direction

- A dedicated personal Saved tab, separate from the task Inbox.
- Text, links, photos/screenshots, and voice captures; preserve original material alongside extracted text and transcripts when available.
- Quick capture, Siri, and the native Share Sheet form the first release's entry points. SMS is deferred.
- No required title, folder, topic, account, or cloud processing before saving.
- Optional suggested labels and actions; creating a task or reminder requires confirmation.
- Local saving, browsing, and basic search remain useful offline and without an account.
- Cloud assistance is deferred. This build saves, searches, recognizes photo text, and transcribes supported recordings on-device.
- Gentle suggestions live within Saved, with at most three items and a specific reason for each.
- Reminders may attach directly to captures, including recurring reminders.
- Creating a task retains the capture and links the two. One capture may have several linked tasks.
- The first release has no shared household collection. Sharing an item or creating a household task requires an explicit content preview.

## Visual authority and arrangement

Mode: Operate. Reuse the current TenoraTheme, semantic color assets, system typography, surface treatment, cards, and button styles. Preserve Dynamic Type and native navigation behavior. The app's current assets are the visual authority for Saved and its Share extension.

Confirmed tab order: Today, Inbox, Saved, Calendar, Habits. Saved is a normal destination, not a central action button disguised as a tab. A separate, consistently placed capture action opens the composer from personal screens. Existing task capture remains explicitly available; the new capture action must not silently change an existing Siri task command into a saved thought.

### Saved collection

1. Saved title and a concise private-visibility indicator. Capture and collection settings are in the toolbar.
2. Search, with a visible placeholder such as “Search your saved thoughts”. Keyboard stays closed on entry.
3. One compact filter row. All is the default; Thoughts, Links, and Media narrow by content type. Topic filters are optional and do not occupy several permanent rows.
4. Small collapsible Pinned section, shown only when populated.
5. Optional Worth another look section, at most three suggestions. This is collapsible and absent when no useful suggestion exists.
6. Stable newest-first feed grouped by local day. Supporting sections never reorder the feed.

Use a single readable column. Short captures show their full text; long captures show a useful excerpt. A link shows title/domain and any accompanying thought. Media uses restrained previews; voice shows duration and a transcript excerpt when available. Missing previews never prevent access to the original.

Use content to establish hierarchy. No completion circles, overdue badges, inbox-zero counters, mandatory processing prompts, or ornamental dashboards. Do not encode content types solely through color.

At large text sizes, controls and metadata wrap; previews yield space to text. Keep essential actions available through labeled controls, not only swipes or long presses.

### Quick capture

Open a focused writing sheet with “What's on your mind?”, one generous text area, a clear Save action, and small labeled controls for supported photo/voice attachments. No separate title or required categorization.

- Preserve an unfinished draft when the sheet closes. Reopen it on the next capture attempt, with a deliberate discard action.
- Save original content locally before offering extraction, labels, or inferred actions.
- On success, show a brief confirmation. If a task was active, offer a quiet return to it without replacing focus.
- An inferred reminder appears as an optional date/time confirmation; it does not block saving the thought.
- A failed save leaves the draft intact and offers retry. Never show “Saved” before durable storage succeeds.
- Recording and attachment processing show their own status. A permission denial does not block text capture.

### Capture detail

The original content leads. Show readable text and native media controls, then optional topics and linked tasks. Transcripts and extracted text remain distinguishable from the original and can be corrected without destroying source material.

Primary actions: Remind me, Make a task, Pin. Secondary actions belong in the item menu: edit, share, cloud-assistance exclusion, and delete. No automatic task creation, assignment, or household sharing.

Make a task opens a short prefilled task sheet. Optional next step and scheduling remain optional. The capture retains a link showing task status; completing a linked task never completes or deletes the capture.

For household tasks, preview the exact text/media selected for sharing. Never expose a private source capture, its transcript, or private source link through shared records.

### Search

Basic local search covers saved text and available extracted text/transcripts, with content-type and topic filters. Search results show the matching excerpt and recognizable source material. Preserve the query when opening an item and returning.

Optional assistance may support descriptive retrieval such as “the restaurant Sarah mentioned”. Results remain linked to actual captures. If assistance is unavailable, exact/basic search continues; do not present invented answers or unsupported results.

### Reminders

A capture reminder opens its original capture. Display the exact interpreted date and time before confirmation; ambiguity must be resolved rather than silently guessed. Recurrence is optional and editable. Reminder state is a small supporting label, not a task checkbox.

Permission-denied and delivery-limited states must be honest and actionable. Existing task-reminder limits are not silently inherited or overridden; choose and verify a compatible capture-reminder policy before shipping. This is an implementation constraint, not a reason to promise delivery.

### Resurfacing

Keep reminders and discovery suggestions distinct. Suggestions initially use only Saved activity: explicit revisit choices, recent searches, and related captures. No task/calendar scanning or household-content processing.

Every suggestion has a reason, for example “Related to your recent garden search”. Age alone is insufficient. Dismissal removes the suggestion without deleting the capture. Cloud-excluded captures stay out of automatic resurfacing. No notification is sent for an ordinary discovery suggestion.

## Cloud and household boundaries

Cloud assistance is deferred for the current TestFlight build. The following cloud controls describe the future direction and are not active in this release.

Cloud assistance is distinct from personal synchronization, backup, and household sharing. Enabling one must not enable any of the others. Before opt-in, explain which content is transmitted, what processing it supports, and how deletion works. Capture exclusions must apply before any processing is queued.

Turning assistance off stops new processing. Provide a clear deletion path for previously processed material and derived records; verify provider retention and deletion capabilities before offering the feature. Local-only mode is a complete, supported mode.

Personal sync and household realtime/offline sync are currently disabled in Tenora. This design does not authorize enabling those gates, reusing the Agent Bridge as a write path, or uploading existing personal data.

## Accepted finishing details

The product owner confirmed these defaults before implementation:

- Recognize explicitly entered hashtags as optional topics. Suggested topics remain editable.
- Support simple checklists within a capture without turning their lines into separate tasks.
- Use a Recently Deleted area with a 30-day recovery period and an explicit immediate-delete option; exclude deleted content from search, reminders, and suggestions.
- Preserve repeat captures rather than silently merging them; optionally show a matching saved link when useful.
- Keep capture originals, attachments, and user corrections covered by export, restore, profile isolation, and deletion. No data-model change ships without migration and preservation verification.
- Treat browser capture, email ingestion, SMS/WhatsApp, shared collections, and task/calendar-based discovery as later scope.

## Complete states and delivery constraints

Cover empty collection, no search results, local save success/failure, interrupted capture, partial transcription, unsupported media, attachment permission denial, notification permission denial, offline operation, unavailable optional assistance, deleted source/task references, and profile changes. Errors preserve the original and explain a recovery action.

Use native text scaling, VoiceOver labels and ordering, adequate contrast, large touch targets, reduced-motion support, and accessible alternatives for media. Keep representative short notes, long notes, mixed media, and large collections usable.

The UI preview is illustrative, uses fictional content, and demonstrates collection, search/filtering, capture, and detail arrangement only. It is not an implemented iOS feature or proof of backend, media, reminder, or cloud capability.

## Verification before release

Prove offline capture and relaunch persistence; draft recovery; source/attachment preservation; profile and household isolation; consent and exclusion enforcement; reminder creation/edit/cancel and permissions; task linking without duplicate creation; source deletion behavior; export/restore; accessible layout at large text sizes; and search over a realistically large collection.

Technical feasibility checks may refine delivery order. Material scope or privacy changes must return for a product decision rather than silently weakening these behaviors.
