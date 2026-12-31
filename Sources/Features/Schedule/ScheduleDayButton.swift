import SwiftUI

/// One day in the schedule strip or the class editor's day picker. At least 44 pt each way.
struct ScheduleDayButton: View {
    var weekday: Int
    var isSelected: Bool
    var isToday = false
    /// Nil hides the dot row.
    var hasClasses: Bool?
    var label: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Text(Fmt.weekdayShort(weekday))
                    .font(.subheadline.weight(isToday ? .bold : isSelected ? .semibold : .regular))
                    .foregroundStyle(isToday ? Color.accentColor : .primary)
                    .fixedSize()
                if let hasClasses {
                    Circle().fill(hasClasses ? Color.accentColor : .clear).frame(width: 5, height: 5)
                }
            }
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
            .background(isSelected ? Color.accentColor.opacity(0.2) : .clear, in: .rect(cornerRadius: 10, style: .continuous))
            .overlay {
                if isSelected { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 1.5) }
            }
            .padding(.horizontal, 1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
