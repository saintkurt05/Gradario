# Gradario

Native iPhone app (SwiftUI + SwiftData, iOS 18+, no third-party code) for a BS InfoSec student at DLSU. It
replaced a spreadsheet, `GENERAL TRACKER.xlsx`. Offline, personal, one user. It must stay usable and keep its data from Y1 T2 until graduation (Y4 T3 or later).

The app is called **Gradario** (renamed from "Kurt's Tracker" on 2026-12-30). The folder, Xcode project, target and bundle ID
keep the old internal name on purpose: a different bundle ID would install as a separate, empty app.

## Personal data and signing
The repository is public, so the owner's data is never in it. These files exist only on the owner's Mac and Git ignores them:
- `Sources/Data/seed.personal.json`: the owner's real starting data, made from the workbook by `Scripts/generate_seed.py`.
  When it is in the project the app imports it on first launch; otherwise it imports `seed.json`, which has the same
  terms, course codes and units, but invented grades, instructors, rooms and class times. Unit tests always use `seed.json`.
- `Config/Local.xcconfig`: the real bundle ID and Apple team. `Config/App.xcconfig` has placeholders and includes it if it exists.
  To set up your own, copy `Config/Local.xcconfig.example`.
- `Phone Backups/`: copies of the app's data.

**Without `Config/Local.xcconfig` the bundle ID is `com.example.gradario`, a different app. Never install such a build on the
owner's phone:** it would sit beside the real app, empty. Check with
`xcodebuild -showBuildSettings -project KurtsTracker.xcodeproj -target KurtsTracker | grep PRODUCT_BUNDLE_IDENTIFIER`.

Never put real grades, names, emails, sections, rooms, IDs or screenshots of them in code, tests, comments or docs.

## Rules
- UI work: read `.claude/skills/swiftui-minimal-ui/SKILL.md` first.
- The workbook is the source of truth for `seed.personal.json`; don't edit that file by hand. Don't type grades, courses or
  cutoffs into Swift. A change to `seed.json` also changes the numbers below and in the tests: work them out by hand.
- Backup copies: an install only overwrites or deletes files carrying its own install ID.
- Never lose data. No store wipes, no changing the bundle ID. New stored properties need defaults. Risky model changes
  need a new `VersionedSchema` (see `AppSchema.swift`).
- No money features (accounts, budget, expenses): the owner uses another app for those and asked for them to be removed.
- Don't invent facts in the UI. If something is unknown, show it as empty.
- The Xcode project uses synchronized folders: new Swift files need no project edit. Never edit `project.pbxproj`.

## Layout and ownership
| Folder | Owner |
|---|---|
| `Sources/App`, `Sources/Models`, `Sources/Shared`, `Scripts`, project file | Lead |
| `Sources/Engine`, `Sources/Data`, `Tests/EngineTests` | engine-dev |
| `Sources/Features/Home`, `Tasks`, `Personal` | home-tasks-ui |
| `Sources/Features/Schedule`, `Courses` | courses-schedule-ui |
| `Sources/Features/Grades`, `TermTransition` | grades-lifecycle-ui |

Write only in your own folders. Need a change elsewhere? Ask its owner (or the Lead for Models/Shared).

## Models (`Sources/Models`)
`Term` → `Course` → `ScheduleSlot`, `GradeComponent`, `GradeCutoff`; `TaskItem` has a `term` plus optional `course` and
`component`. `HabitRule` stands alone. Enums are stored as raw strings with typed
accessors (`course.grade`, `task.type`). Percentages and weights are fractions 0…1. Weekdays are 1 = Sunday … 7 = Saturday;
times are minutes after midnight. Exactly one term is `.active`.

## Shared contracts
- Calculations: `GradeEngine`, `CourseEngine`. Views never compute GPA, standing or weights themselves.
- Strategy engines (pure, never save): `ReverseTargetCalculator` → Course Detail "Grade target" (`CourseTargetSection`);
  `StudyROIRanker` → Home "Closest Jump"; `FragilityAuditor` → Grades Watchlist and the `RiskDot` marks on course and term rows, plus notes
  in Course and Term detail; `GradeBandSimulator` → "Simulate Term Release" sheet (Grades and Term detail).
- `ReverseTarget.assumedFinished`: scored components with no item count. The math counts them as finished, but more items may
  come, so never state "out of reach", "locked in" or "Settled" while it isn't empty (`needsItemCount`: ask for the count instead).
  The simulator then starts at best 4.0 and worst 0.0, unless every component is scored.
- Workload and planning: `WeightClusterDetector.peak(in:now:)` → "Hell Week" banner on Home and Tasks, which opens
  `AppRouter.openTasks(due:)`. `PrerequisiteRippleEngine.ripple(of:to:in:)` → `RippleBanner` wherever a course is moved, dropped or failed.
- `Course.prerequisiteCodes`, `Course.pairedLabCode`, `Course.isLab` (code starts with LBY). `Term.officialReceiptImageData` (external storage)
  and `officialReceiptAddedAt`: set only through `TermService.setReceipt`, with data from `ReceiptImage.prepared(from:)`.
- `SnapshotBackupService`: `run` (launch/background), `backUpNow`, `termLocked`, `saveBeforeRestore`. The free Apple team can't use an iCloud
  container, so snapshots go to `Documents/Backups` plus a folder the user picks (normally in iCloud Drive). Never `Downloads`.
  Limits per kind: 12 automatic (one a day), 12 term, 5 manual, 3 before a restore. Receipts are inside every backup (file version 2).
- `TermService.unknownFinish` marks a term finished on an unrecorded date. Never show it as a date.
- The owner chose these labels, capitals included: "Closest Jump", "Simulate Term Release", "Reset to Tracked".
- Term changes, adding/moving/deleting courses: `TermService`. Backup: `BackupService` (file format), `SnapshotBackupService` + `BackupFolder` (daily copies).
  Reminders: `ReminderPlanner` decides, `ReminderCenter` tells iOS. First launch: `SeedImporter`.
- UI pieces: `Card`, `Pill`, `UrgencyPill`, `ClassModePill`, `SectionTitle`, `RiskDot`, `TermSwitcher`, `onAccent()`, `isLive`, `Wording`, `Fmt`, `DueUrgency`, `AppRouter`.
- Views used across folders (fixed signatures): `TaskEditorView(task:term:course:)` sheet, `PersonalView()` sheet,
  `CourseDetailView(course:)` push, `ScheduleView(term:)` embedded, `FinishTermWizard(term:)` sheet.

## Academic rules (DLSU Student Handbook 2021–2025, 10.5, 11.1, 12.4)
- GPA = Σ(units × grade) ÷ Σ(units) over In-GPA courses with a numeric grade, rounded to 3 decimals; compare the rounded value.
- Average needed = (target × total program units − honor points) ÷ (total − graded units); above 4.0 is "Not possible".
- Dean's List: ≥ 12 graded academic units, no academic grade below 2.0, no 0.0 or F in any course, no academic grade missing;
  ≥ 3.4 First Honors, ≥ 3.0 Second Honors; "(provisional)" if any graded course in the term is Provisional.
- A failing grade in any course makes Latin honors "Not eligible (failing grade)".

## Known-good numbers (sample data, `seed.json`)
75 courses, 169 academic units. Y1 T1 GPA 42.5 ÷ 14 = 3.036 (Second Honors). Y1 T2 GPA 58.5 ÷ 17 = 3.441 (First Honors, provisional).
CGPA 101 ÷ 31 = 3.258. 17 provisional units, 0 failing, Honorable Mention.
Needed on the remaining 138 units: 3.187 / 3.432 / 3.677 / 3.922.

## Checking your work
- `Scripts/typecheck.sh Home Tasks` type-checks shared code plus the named feature folders in seconds.
- `Scripts/test-engine.sh ["iPhone 17"]` runs the unit tests without the UI folders.
- Full: `xcodebuild test -project KurtsTracker.xcodeproj -scheme KurtsTracker -destination "platform=iOS Simulator,name=iPhone 17"`
