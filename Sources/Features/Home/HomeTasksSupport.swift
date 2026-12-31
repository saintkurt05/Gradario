import Combine
import SwiftData
import SwiftUI

// Small helpers shared by the Home, Tasks and Personal folders.

/// Date formats that `Fmt` doesn't have.
enum HomeTasksFormat {
    /// "Friday, January 9"
    static func longDay(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

/// Text ↔ number for fields that validate on every keystroke.
enum HomeTasksNumber {
    static func text(_ value: Double?) -> String {
        value.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...4))) } ?? ""
    }
    static func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
    static func parse(_ text: String) -> Double? {
        let locale = Locale.current
        var t = text.trimmingCharacters(in: .whitespaces)
        if let group = locale.groupingSeparator { t = t.replacingOccurrences(of: group, with: "") }
        if let point = locale.decimalSeparator { t = t.replacingOccurrences(of: point, with: ".") }
        guard !t.isEmpty, t.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
        return Double(t)
    }
}

extension ModelContext {
    /// Saves now, and undoes the change if the save fails so the screen matches what is stored.
    func homeTasksSave() throws {
        do { try save() } catch {
            rollback()
            throw error
        }
    }
}

/// Labelled number field with the decimal pad.
struct HomeTasksNumberField: View {
    var title: String
    var prompt: String = "0"
    @Binding var text: String

    var body: some View {
        LabeledContent(title) {
            TextField(title, text: $text, prompt: Text(prompt))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
        }
    }
}

/// Inline validation message: red symbol, readable text.
struct HomeTasksFieldError: View {
    var message: String
    var body: some View {
        Label {
            Text(message).foregroundStyle(.primary)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
        }
        .font(.subheadline)
    }
}

/// Keeps `now` current: every minute, at midnight and when the app comes back to the foreground.
private struct HomeTasksClock: ViewModifier {
    @Binding var now: Date
    @Environment(\.scenePhase) private var scenePhase
    private static let ticks = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { if scenePhase == .active { now = .now } }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in now = .now }
            .onReceive(Self.ticks) { date in
                if !Calendar.current.isDate(date, equalTo: now, toGranularity: .minute) { now = date }
            }
    }
}

/// Cancel and Save for an editor sheet. Typed changes can't be lost by a swipe or a stray Cancel.
private struct HomeTasksEditorChrome: ViewModifier {
    var title: String
    var hasChanges: Bool
    var canSave: Bool
    var isBusy: Bool
    var save: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var askingToDiscard = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .disabled(isBusy)
            .interactiveDismissDisabled(hasChanges || isBusy)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if hasChanges { askingToDiscard = true } else { dismiss() } }
                        .disabled(isBusy)
                        .confirmationDialog("Discard your changes?", isPresented: $askingToDiscard, titleVisibility: .visible) {
                            Button("Discard changes", role: .destructive) { dismiss() }
                            Button("Keep editing", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave || isBusy)
                }
            }
            .homeTasksKeyboardDone()
    }
}

extension View {
    func homeTasksClock(_ now: Binding<Date>) -> some View { modifier(HomeTasksClock(now: now)) }

    func homeTasksEditorChrome(_ title: String, hasChanges: Bool, canSave: Bool, isBusy: Bool = false,
                               save: @escaping () -> Void) -> some View {
        modifier(HomeTasksEditorChrome(title: title, hasChanges: hasChanges, canSave: canSave, isBusy: isBusy, save: save))
    }

    /// Number pads have no return key, so the keyboard gets a Done button.
    func homeTasksKeyboardDone() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }

    /// Alert that shows while `message` is set.
    func homeTasksAlert(_ title: String, message: Binding<String?>) -> some View {
        alert(title, isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } }),
              presenting: message.wrappedValue) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
    }
}
