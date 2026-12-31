import SwiftUI

/// White-on-grouped card. Use inside a ScrollView with `.background(Color(.systemGroupedBackground))`.
/// Never nest one card in another.
struct Card<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16, style: .continuous))
    }
}

/// Small status label. The text stays in the primary color for contrast; only the fill and icon carry the tint.
struct Pill: View {
    var text: String
    var symbol: String?
    var tint: Color = .secondary
    init(_ text: String, symbol: String? = nil, tint: Color = .secondary) {
        self.text = text
        self.symbol = symbol
        self.tint = tint
    }
    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true) }
            Text(text)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(tint.opacity(0.15), in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

struct UrgencyPill: View {
    var urgency: DueUrgency
    var body: some View {
        switch urgency {
        case .overdue: Pill(urgency.label, symbol: "exclamationmark.circle.fill", tint: .red)
        case .today: Pill(urgency.label, symbol: "clock.fill", tint: .orange)
        default: Pill(urgency.label)
        }
    }
}

struct ClassModePill: View {
    var mode: ClassMode
    var body: some View { Pill(mode.shortLabel, symbol: mode.symbol, tint: mode == .online ? .blue : .green) }
}

/// Section title for card-based (ScrollView) screens. Lists use the native `Section("…")` header.
struct SectionTitle<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: Trailing
    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }
    var body: some View {
        HStack {
            Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            trailing
        }
    }
}

/// "Y1 T2 ▾" menu. Pass nil in `selection` to mean "follow the active term".
struct TermSwitcher: View {
    var terms: [Term]
    @Binding var selection: UUID?
    private var active: Term? { terms.first { $0.status == .active } }
    private var current: Term? { terms.first { $0.id == selection } ?? active }

    var body: some View {
        Menu {
            Picker("Term", selection: Binding(get: { current?.id }, set: { selection = $0 == active?.id ? nil : $0 })) {
                ForEach(terms.sorted { $0.sortIndex < $1.sortIndex }) { term in
                    Text(term.status == .active ? "\(term.code) (current)" : term.code).tag(Optional(term.id))
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(current?.code ?? "Term")
                Image(systemName: "chevron.down").imageScale(.small)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .accessibilityLabel("Term, \(current?.longName ?? "none")")
        .accessibilityHint("Shows another term")
    }
}

/// Small round mark beside a course or term with an honors risk. The shape differs as well as the colour.
/// Scales with the text; align it to the first text baseline.
struct RiskDot: View {
    var severity: HonorsRisk.Severity
    var body: some View {
        Image(systemName: severity == .critical ? "exclamationmark.circle.fill" : "exclamationmark.circle")
            .font(.body)
            .imageScale(.small)
            .foregroundStyle(severity == .critical ? Color.red : Color.orange)
            .accessibilityLabel(severity == .critical ? "Honors at risk" : "Honors warning")
    }
}

/// Quiet amber note about the courses a change would affect.
struct RippleBanner: View {
    var ripple: CourseRipple
    var body: some View {
        Label {
            Text(ripple.message)
        } icon: {
            Image(systemName: "arrow.triangle.branch").foregroundStyle(.orange).accessibilityHidden(true)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}
