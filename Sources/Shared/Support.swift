import SwiftData
import SwiftUI

extension PersistentModel {
    /// False once the object was deleted or replaced by a restore. Check before reading a model that
    /// may outlive its row or sheet.
    var isLive: Bool { !isDeleted && modelContext != nil }
}

extension GradeValue {
    /// In-GPA courses take 4.0–0.0; the others take P or F.
    func fits(inGPA: Bool) -> Bool { inGPA == (points != nil) }
}

extension View {
    /// For labels on `.borderedProminent`: white on the dark-green accent in light mode, black on the
    /// light-green accent in dark mode.
    func onAccent() -> some View { foregroundStyle(Color(.systemBackground)) }
}

/// Use for every "couldn't save" alert so the tabs say the same thing.
enum Wording {
    static let saveFailed = "Couldn't save"
    static let separator = " · "
}
