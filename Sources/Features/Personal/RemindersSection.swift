import SwiftData
import SwiftUI
import UIKit

struct RemindersSection: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @AppStorage(ReminderSettings.Key.tasks) private var tasks = false
    @AppStorage(ReminderSettings.Key.classes) private var classes = false
    @AppStorage(ReminderSettings.Key.evening) private var evening = ReminderSettings().eveningMinutes
    @AppStorage(ReminderSettings.Key.lead) private var leadHours = ReminderSettings().leadHours
    @AppStorage(ReminderSettings.Key.classLead) private var classLead = ReminderSettings().classLeadMinutes
    /// The form shows the alert: a modifier on a Section repeats for each of its rows.
    @Binding var askingForSettings: Bool

    var body: some View {
        Section {
            Toggle("Task deadlines", isOn: allowed($tasks))
            if tasks {
                DatePicker("Evening before", selection: Binding(get: { Fmt.date(minutes: evening) }, set: { evening = Fmt.minutes(from: $0) }),
                           displayedComponents: .hourAndMinute)
                Picker("Before due time", selection: $leadHours) {
                    ForEach(ReminderSettings.leadChoices, id: \.self) { Text($0 == 1 ? "1 hour" : "\($0) hours").tag($0) }
                }
            }
            Toggle("Classes", isOn: allowed($classes))
            if classes {
                Picker("Before class", selection: $classLead) {
                    ForEach(ReminderSettings.classLeadChoices, id: \.self) { Text("\($0) minutes").tag($0) }
                }
            }
            if ReminderCenter.shared.isBlocked {
                Label {
                    Text("Notifications are off for this app in Settings, so reminders can't appear.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.subheadline)
                Button("Open Settings", action: openSettings)
            }
        } header: {
            Text("Reminders")
        } footer: {
            Text(footer)
        }
        .onChange(of: [tasks ? 1 : 0, classes ? 1 : 0, evening, leadHours, classLead]) { ReminderCenter.shared.syncSoon(context) }
    }

    private var footer: String {
        var parts: [String] = []
        if tasks { parts.append("Tasks due any time that day also remind you at \(Fmt.time(8 * 60)).") }
        if classes { parts.append("Class reminders repeat every week, holidays and breaks included. Turn them off when you have no classes.") }
        return parts.isEmpty ? "Get a notification before something is due or a class starts." : parts.joined(separator: "\n\n")
    }

    /// Asks for permission when a switch is turned on, and turns it back off if the answer is no.
    private func allowed(_ isOn: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { isOn.wrappedValue }, set: { wanted in
            isOn.wrappedValue = wanted
            guard wanted else { return }
            Task {
                if await !ReminderCenter.shared.requestAccess() {
                    isOn.wrappedValue = false
                    askingForSettings = true
                }
            }
        })
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
    }
}
