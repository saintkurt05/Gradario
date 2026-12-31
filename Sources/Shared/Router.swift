import SwiftUI

enum AppTab: Hashable { case home, tasks, courses, grades }

/// Lets one tab open another, e.g. a Home card opening Tasks. Read with `@Environment(AppRouter.self)`.
@Observable
final class AppRouter {
    var tab: AppTab = .home
    /// Bumped when another tab links here. The tab reacts with `onChange`: active term, default
    /// filter, popped to its root.
    private(set) var tasksRequest = 0
    private(set) var scheduleRequest = 0
    /// Due-date window Tasks should show, set together with `tasksRequest`. Nil = no window.
    private(set) var tasksWindow: ClosedRange<Date>?

    func openCurrentTasks() { openTasks(due: nil) }
    /// Opens the current term's open tasks, limited to those due in `window`.
    func openTasks(due window: ClosedRange<Date>?) { tasksWindow = window; tasksRequest += 1; tab = .tasks }
    func openCurrentSchedule() { scheduleRequest += 1; tab = .courses }
}
