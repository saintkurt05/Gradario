import SwiftData
import SwiftUI
/// CONTRACT: push inside a NavigationStack.
struct CourseDetailView: View {
    init(course: Course) {}
    init(courseID: PersistentIdentifier, opensTarget: Bool = false) {}
    var body: some View { Text("Course") }
}
