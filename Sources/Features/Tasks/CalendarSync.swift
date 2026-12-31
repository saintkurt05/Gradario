import EventKit
import Foundation

enum CalendarSyncError: LocalizedError, Equatable {
    case accessOff
    case noCalendar
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .accessOff: "Gradario doesn't have full access to your calendar. You can allow it in Settings."
        case .noCalendar: "There is no calendar to add events to. Turn one on in the Calendar app, then try again."
        case .failed(let reason): reason
        }
    }
}

/// One calendar event per task, found again through `TaskItem.calendarEventID`.
@MainActor
enum CalendarSync {
    struct Details: Equatable {
        var title: String
        var due: Date
        var hasTime: Bool
        var url: URL?
    }

    private static let store = EKEventStore()
    private static var hasAccess: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }

    /// Shows the system prompt the first time only.
    static func requestAccess() async throws {
        if hasAccess { return }
        let granted: Bool
        do { granted = try await store.requestFullAccessToEvents() } catch { throw CalendarSyncError.accessOff }
        guard granted else { throw CalendarSyncError.accessOff }
    }

    /// True only when we can look and the event is gone, i.e. it was deleted in the Calendar app.
    static func isMissing(eventID: String) -> Bool {
        hasAccess && store.event(withIdentifier: eventID) == nil
    }

    /// Updates the event, or creates one when there is none (or it was deleted). Returns its identifier.
    static func save(_ details: Details, eventID: String?) async throws -> String {
        try await requestAccess()
        let event: EKEvent
        if let eventID, let existing = store.event(withIdentifier: eventID) {
            event = existing
        } else {
            guard let calendar = store.defaultCalendarForNewEvents else { throw CalendarSyncError.noCalendar }
            event = EKEvent(eventStore: store)
            event.calendar = calendar
        }
        event.title = details.title
        event.url = details.url
        event.isAllDay = !details.hasTime
        let start = details.hasTime ? details.due : Calendar.current.startOfDay(for: details.due)
        event.startDate = start
        event.endDate = start
        do { try store.save(event, span: .thisEvent, commit: true) } catch {
            store.reset()
            throw CalendarSyncError.failed(error.localizedDescription)
        }
        guard let id = event.eventIdentifier else { throw CalendarSyncError.failed("The calendar didn't confirm the event.") }
        return id
    }

    /// Does nothing when the event is already gone.
    static func remove(eventID: String) async throws {
        // Never asked on this phone: the ID came from a backup, so there is nothing of ours to remove.
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined { return }
        try await requestAccess()
        guard let event = store.event(withIdentifier: eventID) else { return }
        do { try store.remove(event, span: .thisEvent, commit: true) } catch {
            store.reset()
            throw CalendarSyncError.failed(error.localizedDescription)
        }
    }
}
