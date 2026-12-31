import SwiftUI
/// CONTRACT: present as a sheet. Owns its NavigationStack. nil task = new task in `term` (and `course`).
struct TaskEditorView: View {
    var task: TaskItem? = nil
    var term: Term? = nil
    var course: Course? = nil
    var body: some View { Text("Task") }
}
