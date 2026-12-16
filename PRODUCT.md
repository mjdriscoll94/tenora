# Tenora Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Users

Tenora serves people managing work and home responsibilities who benefit from ADHD-friendly
continuity support. Adults can use a private personal space offline and may optionally join
a household with other authenticated adults.

## Product Purpose

Tenora helps a person decide what to do now, preserve their place when interrupted, and
return to important work without relying on memory. Its household layer coordinates work
that members deliberately share while keeping each adult's personal information private.

## Positioning

Tenora is built around executive-function failure points: losing a thread, getting stuck,
overcommitting available capacity, and forgetting to return. Tasks, calendar availability,
working hours, recovery tools, and practical habit check-ins work together to preserve
continuity rather than merely store lists.

## Operating Context

The product is used throughout the day on iPhone, iPad, and Mac. It must remain useful
offline, adapt from compact touch layouts to larger keyboard-and-pointer windows, and keep
personal and household scopes visibly separate.

## Capabilities and Constraints

- Five primary areas: Today, Inbox, Saved, Calendar, and Habits.
- Local-first SwiftData persistence with optional adult authentication and household tools.
- Personal tasks, habits, calendar details, working hours, capacity, and recovery state are
  private by default.
- The app remains usable without an account.
- Existing bundle identifiers, App Group, stable record identifiers, and iOS 17 deployment
  baseline are preserved.
- Production personal sync remains disabled until its signed multi-device safety gate passes.

## Brand Commitments

The product name is Tenora. The existing app icon, forest-and-copper palette, native system
typography, concise supportive language, and non-punitive ADHD experience are established
commitments.

## Evidence on Hand

- Product and privacy brief: `docs/tenora/PROJECT_BRIEF.md`
- Architecture and persistence inventory: `docs/tenora/ARCHITECTURE.md`
- Accepted decisions: `docs/tenora/DECISIONS.md`
- Delivery roadmap and verified progress: `docs/tenora/ROADMAP.md` and
  `docs/tenora/PROGRESS.md`
- Production app icon and brand assets in `Tenora/Resources/Assets.xcassets`

## Product Principles

1. Preserve the user's thread instead of depending on memory.
2. Keep personal information private unless the user deliberately shares it.
3. Stay useful offline and make recovery from interruption easy.
4. Adapt to the device and input method without changing the product's mental model.
5. Use concise, supportive language without framing postponement or reduced capacity as
   failure.

## Accessibility & Inclusion

Tenora supports Dynamic Type, VoiceOver labels, Dark Mode, touch, keyboard, and pointer
input. Core workflows must remain available at accessibility text sizes and in compact
multitasking windows.
