import Foundation

/// The dated copies in one folder. Touches only files this install made, so a reinstalled app can
/// never overwrite or clear out the backups of the app before it, nor files saved by hand.
struct BackupFolder {
    struct Copy: Identifiable, Equatable {
        enum Kind: Equatable { case automatic, termLock, manual, beforeRestore }
        var url: URL
        /// Read from the file name, like `savedAt`.
        var kind: Kind
        /// Falls back to the file's own date when the name has no time.
        var savedAt: Date?
        /// Tells apart copies made in the same minute, 1 for the first.
        fileprivate var order = 1
        var isBeforeRestore: Bool { kind == .beforeRestore }
        var id: String { url.lastPathComponent }
    }

    // Each kind has its own limit, so tapping "Back Up Now" can't push out the daily or term copies.
    static let automaticLimit = 12
    static let termLockLimit = 12
    static let manualLimit = 5
    static let beforeRestoreLimit = 3
    static func limit(for kind: Copy.Kind) -> Int {
        switch kind {
        case .automatic: automaticLimit
        case .termLock: termLockLimit
        case .manual: manualLimit
        case .beforeRestore: beforeRestoreLimit
        }
    }

    var directory: URL
    /// Short and random, made once per install.
    var installID: String

    /// Newest first.
    func copies() -> [Copy] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        return names.compactMap(copy(named:)).sorted {
            ($0.savedAt ?? .distantPast, $0.order, $0.id) > ($1.savedAt ?? .distantPast, $1.order, $1.id)
        }
    }

    /// Automatic copies: one file a day; a later save on the same day replaces it.
    func saveDaily(_ data: Data, on date: Date = .now) throws { try save(data, kind: .automatic, on: date) }

    /// Kept apart from the other copies, so an unwanted restore can always be undone.
    func saveBeforeRestore(_ data: Data, on date: Date = .now) throws { try save(data, kind: .beforeRestore, on: date) }

    func save(_ data: Data, kind: Copy.Kind, on date: Date = .now) throws {
        let existing = copies()
        let replaced = kind == .automatic
            ? existing.filter { $0.kind == .automatic && $0.savedAt.map(Fmt.dayKey) == Fmt.dayKey(date) } : []
        let minute = Self.stamp(date)
        let sameMinute = existing.filter { copy in
            !replaced.contains(copy) && copy.savedAt.map(Self.stamp) == minute
        }
        // One more than the highest, not the first free number, so the newest always sorts first.
        let order = (sameMinute.map(\.order).max() ?? 0) + 1
        let name = "Gradario-\(minute)\(Self.tag(kind))\(order > 1 ? "-\(order)" : "")-\(installID).json"
        try write(data, name: name)
        // Only after the new file is safely there.
        for copy in replaced where copy.id != name { delete(copy) }
        // A wrong clock can date older files later, so the new one is never the one to go.
        let older = copies().filter { $0.kind == kind && $0.id != name }
        for copy in older.dropFirst(Self.limit(for: kind) - 1) { delete(copy) }
    }

    // MARK: File names

    // Gradario-2026-12-30_2259-a1b2c3.json, with "-termlock", "-manual" or "-before-restore" after the time for the other
    // kinds, then "-2", "-3"… within one minute. Until December 2026 the names were "Gradario auto 2026-12-30 a1b2c3.json"
    // and "Gradario before restore 2026-12-30 225901 a1b2c3.json".

    private static func tag(_ kind: Copy.Kind) -> String {
        switch kind {
        case .automatic: ""
        case .termLock: "-termlock"
        case .manual: "-manual"
        case .beforeRestore: "-before-restore"
        }
    }
    /// "2026-12-30_2259"
    private static func stamp(_ date: Date) -> String {
        let time = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: date)
        return Fmt.dayKey(date) + String(format: "_%02d%02d", time.hour ?? 0, time.minute ?? 0)
    }
    private static func date(day: Substring, time: Substring) -> Date? {
        let day = day.split(separator: "-").compactMap { Int($0) }
        let clock = Array(time).compactMap(\.wholeNumberValue)
        guard day.count == 3, clock.count == 4 || clock.count == 6 else { return nil }
        let calendar = Calendar(identifier: .gregorian)
        let parts = DateComponents(calendar: calendar, year: day[0], month: day[1], day: day[2], hour: clock[0] * 10 + clock[1],
                                   minute: clock[2] * 10 + clock[3], second: clock.count == 6 ? clock[4] * 10 + clock[5] : 0)
        return parts.isValidDate ? calendar.date(from: parts) : nil
    }

    /// Nil for a file this install didn't make.
    private func copy(named name: String) -> Copy? {
        let url = directory.appending(path: name)
        func fileDate() -> Date? { try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        if name.hasSuffix("-\(installID).json") {
            let stem = name.dropLast(installID.count + 6)
            guard let match = stem.wholeMatch(of: #/Gradario-(\d{4}-\d\d-\d\d)_(\d{4})(-termlock|-manual|-before-restore)?(?:-(\d+))?/#),
                  let kind = [Copy.Kind.automatic, .termLock, .manual, .beforeRestore].first(where: { Self.tag($0) == match.3 ?? "" })
            else { return nil }
            return Copy(url: url, kind: kind, savedAt: Self.date(day: match.1, time: match.2) ?? fileDate(),
                        order: match.4.flatMap { Int($0) } ?? 1)
        }
        guard name.hasSuffix(" \(installID).json") else { return nil }
        let stem = name.dropLast(installID.count + 6)
        if let match = stem.wholeMatch(of: #/Gradario auto (\d{4}-\d\d-\d\d)/#) {
            // The name has no time, so the file's own is used as long as it agrees about the day.
            let date = fileDate()
            let savedAt = date.map(Fmt.dayKey) == String(match.1) ? date : Self.date(day: match.1, time: "0000") ?? date
            return Copy(url: url, kind: .automatic, savedAt: savedAt)
        }
        if let match = stem.wholeMatch(of: #/Gradario before restore (\d{4}-\d\d-\d\d) (\d{6})/#) {
            return Copy(url: url, kind: .beforeRestore, savedAt: Self.date(day: match.1, time: match.2) ?? fileDate())
        }
        return nil
    }

    // MARK: Files

    /// Brings the copies over from the folder used before. A file that can't be moved stays where it is and is tried again next time.
    func moveFiles(from old: URL) {
        let files = FileManager.default
        guard let names = try? files.contentsOfDirectory(atPath: old.path(percentEncoded: false)) else { return }
        try? files.createDirectory(at: directory, withIntermediateDirectories: true)
        // Never replaces a file: moving onto an existing name fails.
        for name in names { try? files.moveItem(at: old.appending(path: name), to: directory.appending(path: name)) }
        if (try? files.contentsOfDirectory(atPath: old.path(percentEncoded: false)))?.isEmpty == true { try? files.removeItem(at: old) }
    }

    private func write(_ data: Data, name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try coordinate(directory.appending(path: name), .forReplacing) { try data.write(to: $0, options: .atomic) }
    }

    private func delete(_ copy: Copy) {
        try? coordinate(copy.url, .forDeleting) { try FileManager.default.removeItem(at: $0) }
    }

    /// iCloud Drive syncs these files from another process, so every change is coordinated.
    private func coordinate(_ url: URL, _ options: NSFileCoordinator.WritingOptions, _ work: (URL) throws -> Void) throws {
        var coordinationError: NSError?
        var result: Result<Void, Error> = .success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: options, error: &coordinationError) { target in
            result = Result { try work(target) }
        }
        if let coordinationError { throw coordinationError }
        try result.get()
    }
}
