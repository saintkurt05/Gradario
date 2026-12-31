import SwiftData
import SwiftUI

// Helpers shared by the Courses and Schedule folders.

/// Parsing and printing for text drafts. Text (not a formatted value) so totals and validation update on every key.
enum CourseInput {
    static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    static func number(_ text: String) -> Double? {
        guard let v = Double(trim(text).replacingOccurrences(of: ",", with: ".")), v.isFinite else { return nil }
        return v
    }
    /// 0.6 → "60", 0.875 → "87.5"
    static func percentText(_ fraction: Double) -> String {
        let p = (fraction * 10_000).rounded() / 100
        return p == p.rounded() ? String(Int(p)) : String(format: "%g", p)
    }
    /// "60" → 0.6
    static func fraction(_ text: String) -> Double? { number(text).map { ($0 * 100).rounded() / 10_000 } }

    static func units(_ text: String) -> Double? {
        guard let v = number(text), (0...30).contains(v) else { return nil }
        return v
    }
    /// "20% left to assign", "10% over", or nil at 100% (same rounding tolerance as CourseEngine).
    static func weightGap(_ total: Double) -> String? {
        let gap = 1 - total
        if abs(gap) <= 0.0005 + 1e-9 { return nil }
        return gap > 0 ? "\(Fmt.percent(gap)) left to assign" : "\(Fmt.percent(-gap)) over"
    }
    /// "97% and up". Keeps a second decimal, so a custom 87.25% isn't shown as 87.3%.
    static func cutoffText(_ minimum: Double) -> String { "\(percentText(minimum))% and up" }
    static func plural(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }
}

extension ModelContext {
    /// Finds an object that still exists.
    func courseUILive<T: PersistentModel>(_ id: PersistentIdentifier, as type: T.Type) -> T? {
        if let known: T = registeredModel(for: id), known.isLive { return known }
        return (try? fetch(FetchDescriptor<T>()))?.first { $0.persistentModelID == id }
    }
}

extension Course {
    /// "SCPROG1 is already in Y1 T2.", or nil. The same code in another term is a retake and fine.
    static func duplicateMessage(_ code: String, in term: Term?, except course: PersistentIdentifier? = nil) -> String? {
        guard let term, term.isLive else { return nil }
        let code = CourseInput.trim(code)
        let taken = term.courses.contains {
            $0.isLive && $0.persistentModelID != course && $0.code.caseInsensitiveCompare(code) == .orderedSame
        }
        return taken ? "\(code) is already in \(term.code)." : nil
    }
}

extension Term {
    /// Honors risks by course ID. Works through the whole term, so call it once per screen, not once per row.
    var courseRisks: [UUID: HonorsRisk] {
        guard isLive, courses.allSatisfy(\.isLive) else { return [:] }
        return Dictionary(FragilityAuditor.risks(in: self).compactMap { risk in risk.courseID.map { ($0, risk) } },
                          uniquingKeysWith: { $0.severity >= $1.severity ? $0 : $1 })
    }
}

struct CourseUIMissing: LocalizedError {
    var errorDescription: String? { "This item no longer exists. Close this screen and try again." }
}

/// Quiet inline caution: orange symbol, readable text.
struct CourseInlineNote: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label {
            Text(text).foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityHidden(true)
        }
        .font(.footnote)
    }
}

/// "Title ........ Edit" list section header. The action is optional so every header on a screen looks the same.
struct CourseSectionHeader: View {
    var title: String
    var action: String?
    var actionLabel = ""
    var perform: () -> Void = {}
    var body: some View {
        HStack {
            Text(title)
            if let action {
                Spacer()
                Button(action: perform) {
                    Text(action).font(.subheadline).frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(.rect)
                }
                .accessibilityLabel(actionLabel)
            }
        }
        .textCase(nil)
    }
}

/// Labelled text field whose label stays visible while typing.
struct CourseTextRow: View {
    var title: String
    @Binding var text: String
    var prompt: String = "Optional"
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let field = TextField(title, text: $text, prompt: Text(prompt))
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).foregroundStyle(.secondary).accessibilityHidden(true)
                field
            }
        } else {
            LabeledContent(title) { field.multilineTextAlignment(.trailing) }
        }
    }
}

/// Whole-percent entry with a visible % sign.
struct CoursePercentEntry: View {
    var label: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 4) {
            TextField(label, text: $text, prompt: Text("0"))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .accessibilityLabel("\(label), percent")
            Text("%").foregroundStyle(.secondary).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
    }
}

private struct CourseEditorChrome: ViewModifier {
    var title: String
    var saveLabel: String
    var canSave: Bool
    var hasChanges: Bool
    var onSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsDiscard = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasChanges { confirmsDiscard = true } else { dismiss() } }
                        .confirmationDialog("Discard your changes?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                            Button("Discard changes", role: .destructive) { dismiss() }
                            Button("Keep editing", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saveLabel, action: onSave).disabled(!canSave)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
    }
}

extension View {
    /// Cancel/Save toolbar, discard confirmation and keyboard Done button for the editor sheets.
    func courseEditor(_ title: String, saveLabel: String = "Save", canSave: Bool, hasChanges: Bool, onSave: @escaping () -> Void) -> some View {
        modifier(CourseEditorChrome(title: title, saveLabel: saveLabel, canSave: canSave, hasChanges: hasChanges, onSave: onSave))
    }

    func courseErrorAlert(_ message: Binding<String?>) -> some View {
        alert(Wording.saveFailed, isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
