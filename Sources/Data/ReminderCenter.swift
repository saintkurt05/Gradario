import Foundation
import Observation
import SwiftData
import UserNotifications

/// Keeps iOS's pending notifications equal to what `ReminderPlanner` wants.
@MainActor @Observable
final class ReminderCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ReminderCenter()

    /// Reminders are switched on here but blocked in iOS Settings.
    private(set) var isBlocked = false
    /// The tab a tapped notification asks for. RootView opens it and sets it back to nil.
    var requestedTab: AppTab?

    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var needsAnotherSync = false
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    private var center: UNUserNotificationCenter { .current() }

    /// Must run before the app finishes launching, or a tap that opens the app is lost.
    func start() { center.delegate = self }

    /// Shows the system prompt the first time only.
    func requestAccess() async -> Bool { (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false }

    /// Waits a moment, because one edit can save several times.
    func syncSoon(_ context: ModelContext) {
        scheduled?.cancel()
        scheduled = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { await sync(context) }
        }
    }

    func sync(_ context: ModelContext) async {
        guard !isSyncing else { needsAnotherSync = true; return }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            needsAnotherSync = false
            await apply(context)
        } while needsAnotherSync
    }

    private func apply(_ context: ModelContext) async {
        let settings = ReminderSettings(.standard)
        let status = await center.notificationSettings().authorizationStatus
        isBlocked = (settings.tasks || settings.classes) && status == .denied
        let pending = Set(await center.pendingNotificationRequests().map(\.identifier))
        // On a failed read, leave the reminders that exist alone.
        guard let tasks = try? context.fetch(FetchDescriptor<TaskItem>()),
              let slots = try? context.fetch(FetchDescriptor<ScheduleSlot>()) else { return }
        let planned = ReminderPlanner.plan(tasks: tasks, slots: slots, settings: settings)
        center.removePendingNotificationRequests(withIdentifiers: Array(pending.subtracting(planned.map(\.id))))
        for reminder in planned {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.when, repeats: reminder.repeats)
            try? await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .list, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let isClass = response.notification.request.identifier.hasPrefix(ReminderPlanner.classPrefix)
        await MainActor.run { requestedTab = isClass ? .courses : .tasks }
    }
}
