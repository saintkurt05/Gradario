import SwiftData
import SwiftUI

/// Prerequisites and lab pairs, matched by course code. Retakes share a code, so they share a partner too.
enum CourseLinks {
    static func key(_ code: String) -> String { CourseInput.trim(code).uppercased() }

    /// Partner code by course key. A pair may be stored on either course; what a course stores itself wins.
    static func partners(in courses: [Course]) -> [String: String] {
        var own: [String: String] = [:], reverse: [String: String] = [:]
        for course in courses where course.isLive {
            guard let partner = course.pairedLabCode.map(CourseInput.trim), !partner.isEmpty else { continue }
            let mine = key(course.code), theirs = key(partner)
            guard mine != theirs else { continue }
            if own[mine] == nil { own[mine] = partner }
            if reverse[theirs] == nil { reverse[theirs] = course.code }
        }
        return own.merging(reverse) { stored, _ in stored }
    }

    /// Pairs `course` with `partner`, or clears its pair. Writes both sides and frees whoever either was paired with.
    static func setPartner(_ partner: String?, of course: Course, in courses: [Course]) {
        let mine = key(course.code), theirs = partner.map(key)
        for other in courses where other.isLive {
            let code = key(other.code)
            if code == mine {
                other.pairedLabCode = partner
            } else if code == theirs {
                other.pairedLabCode = course.code
            } else if let stored = other.pairedLabCode.map(key), stored == mine || stored == theirs {
                other.pairedLabCode = nil
            }
        }
    }

    /// Call after changing a course's code, so links to it follow. A retake that keeps the old code keeps the links.
    static func codeChanged(from old: String, to new: String, in courses: [Course]) {
        let oldKey = key(old), live = courses.filter(\.isLive)
        guard oldKey != key(new), !live.contains(where: { key($0.code) == oldKey }) else { return }
        for course in live {
            if course.prerequisiteCodes.contains(where: { key($0) == oldKey }) {
                course.prerequisiteCodes = course.prerequisiteCodes.map { key($0) == oldKey ? new : $0 }
            }
            if let partner = course.pairedLabCode, key(partner) == oldKey { course.pairedLabCode = new }
        }
    }

    /// Keys of the courses that need `course` first, directly or through others. Safe with loops.
    static func dependents(of course: Course, in courses: [Course]) -> Set<String> {
        var needing: [String: Set<String>] = [:]
        for other in courses where other.isLive {
            for code in other.prerequisiteCodes { needing[key(code), default: []].insert(key(other.code)) }
        }
        var found: Set<String> = [], queue = [key(course.code)]
        while let next = queue.popLast() {
            for code in needing[next] ?? [] where found.insert(code).inserted { queue.append(code) }
        }
        return found
    }
}

/// One course code to choose from. Values only.
struct CourseLinkOption: Equatable, Identifiable {
    var id: String
    var code: String
    var aliases = ""
    /// Terms holding this code, earliest first. Empty when it isn't in the plan any more.
    var termCodes: [String] = []
    var isLab = false
    var isInPlan = true
    /// The code it is paired with now.
    var partner: String?

    func matches(_ search: String) -> Bool {
        let text = CourseInput.trim(search)
        return text.isEmpty || [code, aliases].contains { $0.localizedCaseInsensitiveContains(text) }
    }
}

struct CourseLinksDraft: Equatable, Identifiable {
    let id: PersistentIdentifier
    let code: String
    let isLab: Bool
    let termCode: String?
    /// Every other code in the plan in term order, then linked codes that aren't in the plan.
    let options: [CourseLinkOption]
    /// Courses that come after this one, so they can't also come before it.
    let dependents: Set<String>
    var prerequisites: Set<String>
    var partner: String?

    init(_ course: Course, in courses: [Course]) {
        let own = CourseLinks.key(course.code)
        let partners = CourseLinks.partners(in: courses)
        id = course.persistentModelID
        code = course.code
        isLab = course.isLab
        termCode = course.term?.code
        dependents = CourseLinks.dependents(of: course, in: courses)

        var options: [CourseLinkOption] = [], index: [String: Int] = [:]
        let ordered = courses.filter(\.isLive).sorted {
            ($0.term?.sortIndex ?? .max, $0.sortOrder, $0.code) < ($1.term?.sortIndex ?? .max, $1.sortOrder, $1.code)
        }
        for other in ordered {
            let key = CourseLinks.key(other.code)
            guard key != own, !key.isEmpty else { continue }
            if let known = index[key] {
                if let term = other.term?.code { options[known].termCodes.append(term) }
            } else {
                index[key] = options.count
                options.append(CourseLinkOption(id: key, code: other.code, aliases: other.aliases,
                                                termCodes: [other.term?.code].compactMap { $0 }, isLab: other.isLab,
                                                partner: partners[key]))
            }
        }
        let stored = course.prerequisiteCodes.filter { ![own, ""].contains(CourseLinks.key($0)) }
        for code in stored + [partners[own]].compactMap({ $0 }) where index[CourseLinks.key(code)] == nil {
            let key = CourseLinks.key(code)
            index[key] = options.count
            options.append(CourseLinkOption(id: key, code: CourseInput.trim(code), isLab: key.hasPrefix("LBY"), isInPlan: false))
        }
        self.options = options
        prerequisites = Set(stored.map(CourseLinks.key))
        partner = partners[own].map(CourseLinks.key)
    }

    static func pairTitle(isLab: Bool) -> String { isLab ? "Paired lecture" : "Paired lab" }

    /// Chosen prerequisites in term order.
    var prerequisiteCodes: [String] { options.filter { prerequisites.contains($0.id) }.map(\.code) }
    var partnerOption: CourseLinkOption? { options.first { $0.id == partner } }
    /// Chosen courses that already need this one first. Only possible in older data.
    var loops: [String] { options.filter { prerequisites.contains($0.id) && dependents.contains($0.id) }.map(\.code) }
}

/// Sheet: a course's prerequisites and its lab or lecture partner.
struct CourseLinksEditor: View {
    private let original: CourseLinksDraft
    @State private var draft: CourseLinksDraft
    @State private var errorText: String?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    init(draft: CourseLinksDraft) {
        original = draft
        _draft = State(initialValue: draft)
    }

    private var pairTitle: String { CourseLinksDraft.pairTitle(isLab: draft.isLab) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        CoursePrerequisitePicker(draft: $draft, original: original)
                    } label: {
                        LabeledContent("Prerequisites", value: draft.prerequisites.isEmpty ? "None" : draft.prerequisiteCodes.joined(separator: ", "))
                    }
                    if !draft.loops.isEmpty {
                        CourseInlineNote("\(draft.loops.formatted(.list(type: .and))) can't come before \(draft.code), because \(draft.code) comes first.")
                    }
                } footer: {
                    Text("Courses you must pass before \(draft.code).")
                }
                Section {
                    NavigationLink {
                        CoursePairPicker(draft: $draft, original: original, title: pairTitle)
                    } label: {
                        LabeledContent(pairTitle, value: draft.partnerOption?.code ?? "None")
                    }
                    if let replaced { CourseInlineNote(replaced) }
                } footer: {
                    Text(draft.isLab ? "The lecture you take with this lab." : "The lab you take with this course.")
                }
            }
            .courseEditor("Linked courses", canSave: true, hasChanges: draft != original, onSave: save)
            .courseErrorAlert($errorText)
        }
        // Also here, so a swipe on a pushed list can't drop the changes.
        .interactiveDismissDisabled(draft != original)
    }

    /// Set when saving would take the chosen partner from another course.
    private var replaced: String? {
        guard draft.partner != original.partner, let option = draft.partnerOption, let current = option.partner,
              CourseLinks.key(current) != CourseLinks.key(draft.code) else { return nil }
        return "\(option.code) is paired with \(current). Saving replaces that pair."
    }

    private func save() {
        do {
            guard let course = context.courseUILive(draft.id, as: Course.self) else { throw CourseUIMissing() }
            let courses = try context.fetch(FetchDescriptor<Course>())
            try context.commit {
                if draft.prerequisites != original.prerequisites { course.prerequisiteCodes = draft.prerequisiteCodes }
                if draft.partner != original.partner {
                    CourseLinks.setPartner(draft.partnerOption?.code, of: course, in: courses)
                }
            }
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}

private struct CourseLinkRow: View {
    var title: String
    var detail: String?
    var isSelected: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                }
                // Row padding lives in the label, not the insets, so the whole row is tappable.
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, alignment: .leading)
                if isSelected {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Every course in the plan by term; tap to tick or untick.
private struct CoursePrerequisitePicker: View {
    @Binding var draft: CourseLinksDraft
    var original: CourseLinksDraft
    @State private var search = ""

    private struct TermGroup: Identifiable { var id: String; var options: [CourseLinkOption] }

    private var missing: [CourseLinkOption] {
        draft.options.filter { !$0.isInPlan && original.prerequisites.contains($0.id) && $0.matches(search) }
    }
    /// Options are already in term order, so equal terms are neighbours.
    private var groups: [TermGroup] {
        var groups: [TermGroup] = []
        for option in draft.options where option.isInPlan && option.matches(search) {
            let title = option.termCodes.first ?? "No term"
            if groups.last?.id == title { groups[groups.count - 1].options.append(option) }
            else { groups.append(TermGroup(id: title, options: [option])) }
        }
        return groups
    }

    var body: some View {
        let missing = missing, groups = groups
        List {
            if !missing.isEmpty {
                Section("Not in your plan") { ForEach(missing) { row($0) } }
            }
            ForEach(groups) { group in
                Section(group.id) { ForEach(group.options) { row($0) } }
            }
        }
        .overlay {
            if missing.isEmpty, groups.isEmpty {
                if CourseInput.trim(search).isEmpty {
                    ContentUnavailableView("No other courses", systemImage: "books.vertical",
                                           description: Text("Add more courses to your plan first."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Course code")
        .textInputAutocapitalization(.characters)
        .autocorrectionDisabled()
        .navigationTitle("Prerequisites")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ option: CourseLinkOption) -> some View {
        let isSelected = draft.prerequisites.contains(option.id)
        let isBlocked = draft.dependents.contains(option.id)
        let others = option.termCodes.dropFirst()
        let detail = isBlocked ? "Comes after \(draft.code)" : others.isEmpty ? nil : "Also in \(others.joined(separator: ", "))"
        return CourseLinkRow(title: option.code, detail: detail, isSelected: isSelected) {
            draft.prerequisites.formSymmetricDifference([option.id])
        }
        .disabled(isBlocked && !isSelected)
    }
}

/// One partner. Labs come first for a lecture, lectures first for a lab, and the course's own term leads.
private struct CoursePairPicker: View {
    @Binding var draft: CourseLinksDraft
    var original: CourseLinksDraft
    var title: String
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    private func options(labs: Bool) -> [CourseLinkOption] {
        let matching = draft.options.filter { $0.isInPlan && $0.isLab == labs && $0.matches(search) }
        let isSameTerm = { (option: CourseLinkOption) in draft.termCode.map(option.termCodes.contains) ?? false }
        return matching.filter(isSameTerm) + matching.filter { !isSameTerm($0) }
    }

    var body: some View {
        let missing = draft.options.filter { !$0.isInPlan && $0.id == original.partner && $0.matches(search) }
        let first = options(labs: !draft.isLab), second = options(labs: draft.isLab)
        let isSearching = !CourseInput.trim(search).isEmpty
        List {
            if !isSearching {
                CourseLinkRow(title: "None", isSelected: draft.partner == nil) { choose(nil) }
            }
            if !missing.isEmpty { Section("Not in your plan") { ForEach(missing) { row($0) } } }
            if !first.isEmpty { Section(draft.isLab ? "Lectures" : "Labs") { ForEach(first) { row($0) } } }
            if !second.isEmpty { Section(draft.isLab ? "Labs" : "Other courses") { ForEach(second) { row($0) } } }
        }
        .overlay {
            if isSearching, missing.isEmpty, first.isEmpty, second.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Course code")
        .textInputAutocapitalization(.characters)
        .autocorrectionDisabled()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ option: CourseLinkOption) -> some View {
        var parts = option.termCodes
        if let partner = option.partner, CourseLinks.key(partner) != CourseLinks.key(draft.code) { parts.append("Paired with \(partner)") }
        return CourseLinkRow(title: option.code, detail: parts.isEmpty ? nil : parts.joined(separator: Wording.separator),
                             isSelected: draft.partner == option.id) { choose(option.id) }
    }

    private func choose(_ id: String?) {
        draft.partner = id
        dismiss()
    }
}
