<div align="center">

# Gradario

**An iPhone tracker for a whole college degree. It tells you what you need on the next exam, not just what you got on the last one.**

<p>
  <img src="https://img.shields.io/badge/SwiftUI-0B6B47?style=flat-square&logo=swift&logoColor=white" alt="SwiftUI">
  <img src="https://img.shields.io/badge/SwiftData-0B6B47?style=flat-square" alt="SwiftData">
  <img src="https://img.shields.io/badge/iOS%2018%2B-1C1C1E?style=flat-square&logo=apple&logoColor=white" alt="iOS 18 or later">
  <img src="https://img.shields.io/badge/works-offline-1C1C1E?style=flat-square" alt="Works offline">
  <img src="https://img.shields.io/badge/tests-135_passing-12915A?style=flat-square" alt="135 tests passing">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-6E6E73?style=flat-square" alt="MIT License"></a>
</p>

[**Run it**](#run-it) · [What it does](#what-it-does) · [How it works](#how-it-works) · [Your data](#your-data) · [Tests](#tests)

<img src="docs/demo.gif" width="280" alt="Tapping the Hell Week banner on Home opens the three tasks behind it, then Grades and a course's grade target">

</div>

Gradario began as a spreadsheet. It is now a native app that holds four years of terms, courses, class times, deadlines and grades, and follows the grading rules of De La Salle University (DLSU) in Manila. No account, no ads, no analytics.

<table align="center">
  <tr>
    <td align="center" valign="top" width="25%">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/home-dark.png">
  <img src="docs/screenshots/home-light.png" width="220" alt="Home screen with a Hell Week warning of 40% total weight across 3 tasks, a CGPA of 3.258, today's classes and the Closest Jump card">
</picture>
<br><b>Home</b>
    </td>
    <td align="center" valign="top" width="25%">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/course-dark.png">
  <img src="docs/screenshots/course-light.png" width="220" alt="Course page at 92.8%, showing an average of 95.80% is needed on the remaining 75% for a 4.0">
</picture>
<br><b>Grade target</b>
    </td>
    <td align="center" valign="top" width="25%">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/grades-dark.png">
  <img src="docs/screenshots/grades-light.png" width="220" alt="Grades screen with a CGPA of 3.258, 31 of 169 units, and the average needed for each Latin honor">
</picture>
<br><b>GPA and honors</b>
    </td>
    <td align="center" valign="top" width="25%">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/ripple-dark.png">
  <img src="docs/screenshots/ripple-light.png" width="220" alt="Edit course screen warning that moving THSSEC1 to Y4 T2 affects THSSEC2 and PRCTSEC">
</picture>
<br><b>Prerequisite warning</b>
    </td>
  </tr>
</table>

<details>
<summary><b>More screens:</b> tasks, simulator, grade screenshot, backup</summary>
<br>

<table align="center">
  <tr>
    <td align="center" valign="top" width="25%">
<img src="docs/screenshots/tasks-light.png" width="220" alt="Tasks filtered to the three due in the next 5 days, with a note that 2 more are not shown">
<br><b>Hell Week tasks</b>
    </td>
    <td align="center" valign="top" width="25%">
<img src="docs/screenshots/simulate-light.png" width="220" alt="Simulator with best, expected and worst grades per course, and a term GPA between 2.118 and 3.529">
<br><b>Simulate Term Release</b>
    </td>
    <td align="center" valign="top" width="25%">
<img src="docs/screenshots/receipt-light.png" width="220" alt="A finished term with its final grades and an attached official grade screenshot">
<br><b>Grade screenshot</b>
    </td>
    <td align="center" valign="top" width="25%">
<img src="docs/screenshots/backup-light.png" width="220" alt="Backup and Restore section with the last snapshot time, Back Up Now and Restore from Snapshot">
<br><b>Backup &amp; Restore</b>
    </td>
  </tr>
</table>

</details>

Every grade, name, room and deadline in these pictures is invented.

## What it does

**Four tabs:** Home, Tasks, Courses and Grades.

### Before the exam

| Feature | The question it answers |
| --- | --- |
| **Grade target** | What average do I need on what's left to get a 4.0, 3.5 or 3.0 in this course? |
| **Closest Jump** | Which course is nearest to its next grade, so an hour of study counts most? |
| **Hell Week banner** | Is too much graded work due close together? It shows up from 20% combined weight or two major tasks, and stays hidden in a normal week. |
| **Simulate Term Release** | If my grades come out like this, what happens to my GPA and Dean's List? |
| **Watchlist** | Which single grade could cost me honors? |

### Until graduation

| Feature | What it protects |
| --- | --- |
| **Linked courses** | Prerequisites and paired labs. Moving, failing or dropping a course warns you which later courses it affects. |
| **Official grade screenshots** | Keep the screenshot of your released grades with the term. It reads "Verified Final" once every grade is final. |
| **Snapshots** | An automatic copy at most once a day, another when you finish a term, and Back Up Now whenever you like. |
| **Finish term** | Locks this term's grades and opens the next one, without retyping anything. |

It also has class schedules, task reminders, optional calendar sync, and Dark Mode and larger text sizes.

If the app doesn't know something, it says so. A quiz with no item count makes the banner say "at least 20%" instead of guessing.

## Run it

You need a Mac with Xcode. The project is built and tested with Xcode 27.3, and there are no packages to install.

```sh
git clone https://github.com/saintkurt05/Gradario.git
cd Gradario
open KurtsTracker.xcodeproj
```

Choose an iPhone simulator and press Run. It starts with a made-up student, so there is something to look at. The project keeps the app's first name, Kurt's Tracker.

**On your own iPhone,** a free Apple ID is enough:

1. Copy the example settings. Git ignores your copy.

   ```sh
   cp Config/Local.xcconfig.example Config/Local.xcconfig
   ```

2. In that file, set your own app ID and team.
3. Choose your iPhone in Xcode and press Run.

> [!NOTE]
> With a free Apple ID, the app stops opening after 7 days. Run it from Xcode again and your data is still there. Keep the same app ID, and don't delete the app first.

### Use it for your own degree

The app comes with DLSU's BS Information Security course list. For another course list, change [`Sources/Data/seed.json`](Sources/Data/seed.json) before the first launch. After that you can edit everything in the app. The honors rules are in [`GradeEngine.swift`](Sources/Engine/GradeEngine.swift).

Set your name in Personal, behind the person icon on Home.

## How it works

Screens never calculate a grade themselves. They ask a small set of engines that only take data in and give an answer back, which is why the math can be tested without opening the app.

```mermaid
flowchart LR
    A["Screens<br>Home, Tasks, Courses, Grades"] --> G["Grade engines<br>GPA, targets, honors"]
    A --> P["Planning engines<br>Hell Week, prerequisites"]
    A --> T["Term service<br>finish, move, retake"]
    G --> D[("SwiftData<br>on your iPhone")]
    P --> D
    T --> D
    D --> S["Snapshots<br>and restore"]
    S --> F["Folder you choose<br>such as iCloud Drive"]

    classDef green fill:#0B6B47,stroke:#074A31,color:#fff
    classDef amber fill:#F2B33D,stroke:#B57F16,color:#1C1C1E
    classDef ink fill:#1C1C1E,stroke:#6E6E73,color:#fff
    classDef blue fill:#2F6FDE,stroke:#1D4A9A,color:#fff
    class A ink
    class G,P,T green
    class D amber
    class S,F blue
```

**The rules it follows**

- GPA is grade × units, divided by units, rounded to three decimals.
- Dean's List needs 12 or more academic units and no grade below 2.0. First Honors starts at 3.4 and Second Honors at 3.0.
- Any failing grade rules out Latin honors.

They come from the DLSU Student Handbook 2021–2025. Check your own handbook before you rely on them.

## Your data

- Everything stays on your iPhone. Gradario has no server and makes no network requests of its own.
- Backups are plain JSON files, with your grade screenshots inside. They are not encrypted, so choose the folder with care.
- Snapshots leave the phone only if you choose a folder for them. **Until you do, losing the phone means losing the snapshots too.**
- Restoring replaces everything in the app, so it saves a copy of your current data first.

## Tests

```sh
xcodebuild test -project KurtsTracker.xcodeproj -scheme KurtsTracker \
  -destination "platform=iOS Simulator,name=iPhone 17"
```

The 135 tests cover the grade math, honors rules, prerequisites, term changes, and backup and restore. Expected results are worked out by hand from the sample student.

They don't tap through the screens. Those were checked by hand in the simulator, in light and dark and at larger text sizes. Two things haven't been tested yet: saving to a real iCloud Drive folder, and a slow photo download from iCloud Photos.

## Credits

Designed by Kurt Encarnacion and built with [Claude Code](https://claude.com/claude-code). The rules it was built under are in [`CLAUDE.md`](CLAUDE.md).

This is a personal student project. It isn't affiliated with or endorsed by De La Salle University.

## License

[MIT](LICENSE)
