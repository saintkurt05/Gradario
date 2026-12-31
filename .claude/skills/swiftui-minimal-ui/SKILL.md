---
name: swiftui-minimal-ui
description: UI rules for Gradario (SwiftUI, iOS 18+). Read before writing, changing or reviewing any SwiftUI view in this project.
---

# Minimal SwiftUI for Gradario

The feel is Apple Reminders + Apple Calendar + Things 3: calm, native, quick. Kurt opens this between
classes, one-handed, for ten seconds. Each screen answers one question at a glance.
(Adapted from the installed `impeccable` skill's iOS, craft-floor and operate references.)

## Structure
- Four tabs, each with its own `NavigationStack` and a large title. Details push with inline titles.
- Sheet = one self-contained task with Cancel and Save/Done in the toolbar. No sheet on a sheet deeper than 2.
- Guard swipe-to-dismiss only when typed changes would be lost (`interactiveDismissDisabled` + confirmation).
- Use the native container first: `List`/`Form` with sections for rows and settings-shaped content.
  `Card` (Sources/Shared) in a `ScrollView` is for the Home and Grades overviews and the class timeline.
- Never nest cards. No spreadsheet-style tables or grids of numbers: turn a table row into a list row with
  one title, one secondary line and one trailing value.

## Color
- Semantic only: `Color(.systemGroupedBackground)`, `Color(.secondarySystemGroupedBackground)`, `.primary`,
  `.secondary`, `Color(.separator)`. No hex or RGB in views. No `.white`/`.black`.
- One accent (`Color.accentColor`) for interactive things. Red = overdue or failing. Orange = today or needs
  attention. Green/blue only in small pills. Never color alone: pair it with a word or symbol.
- Body text ≥ 4.5:1 in light and dark. Don't use `.tertiary` for text people need to read.

## Type and space
- System text styles only (`.title3`, `.headline`, `.body`, `.subheadline`, `.caption`). No fixed point sizes.
- Numbers that change use `.monospacedDigit()`.
- Screen margins 16. Gap between sections 24, between cards 12, inside a card 8–12.
- Dynamic Type: text wraps, it doesn't truncate. Rows that are horizontal switch to vertical at accessibility
  sizes (`ViewThatFits` or `dynamicTypeSize.isAccessibilitySize`). No fixed heights around text.

## Controls
- Native controls: `Picker`, `Toggle`, `DatePicker`, `Stepper`, `Menu`, `swipeActions`, `confirmationDialog`.
- Tap targets ≥ 44×44 pt. Icon-only buttons have an `accessibilityLabel`.
- Swipe actions also exist in a context menu or in the editor. Destructive ones confirm unless trivially undone.
- Field labels stay visible while typing (`LabeledContent`), not placeholder-only. Right keyboard for each field;
  number pads get a Done button in the keyboard toolbar; `scrollDismissesKeyboard(.interactively)`.
- Validate inline next to the field and disable Save with a visible reason.
- SF Symbols only. No emoji. No third-party libraries.

## States, motion, haptics
- Every list has an empty state: `ContentUnavailableView` for a full screen, one quiet line inside a section.
  It says what to do next.
- Errors say what happened and what to do; show them in an alert.
- Animate state changes only (`.snappy`, default springs). Skip movement when `accessibilityReduceMotion` is on.
- `.sensoryFeedback(.success, …)` when a task is completed or a term finished, `.selection` for day/filter
  changes. Nothing else buzzes.

## Words
- Plain and short, sentence case. Buttons name the action: "Add task", "Finish term". No exclamation marks.
- Say "No scores yet", "Setup needed", "Provisional". Dates like "Fri, Jan 9".

## Before you call a view done
Check it in light and dark, at the default and an accessibility text size, on a 390 pt wide screen, empty and
full. If a screen shows more than one primary action or more than about seven things at once, cut it.
