import Foundation
import Observation
import SwiftData
import UIKit

/// Saves a copy whenever the data changed: always on this iPhone, and in a folder the user picked, if any.
/// Runs at launch and each time the app goes to the background, plus on demand and when a term is locked.
@MainActor @Observable
final class SnapshotBackupService {
    static let shared = SnapshotBackupService(
        oldDirectory: .applicationSupportDirectory.appending(path: "Backups", directoryHint: .isDirectory))

    private enum Key {
        static let installID = "backup.installID"
        static let bookmark = "backup.folderBookmark", folderName = "backup.folderName"
        static let localDate = "backup.localDate", localPrint = "backup.localFingerprint"
        static let folderDate = "backup.folderDate", folderPrint = "backup.folderFingerprint"
        static let folderProblem = "backup.folderProblem"
    }

    private(set) var localDate: Date?
    private(set) var localProblem: String?
    private(set) var folderName: String?
    private(set) var folderDate: Date?
    /// Set while copies can't reach the chosen folder. Survives a relaunch, so it isn't missed.
    private(set) var folderProblem: String?
    private(set) var isSavingToFolder = false
    /// Copies waiting for the chosen folder, which is written one at a time.
    @ObservationIgnored private var waiting: [Snapshot] = []

    private struct Snapshot {
        var data: Data
        var fingerprint: String
        var kind: BackupFolder.Copy.Kind
        var date: Date
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let local: BackupFolder

    /// Copies still in `oldDirectory`, where they were kept before, are moved over first.
    init(defaults: UserDefaults = .standard,
         directory: URL = .documentsDirectory.appending(path: "Backups", directoryHint: .isDirectory),
         oldDirectory: URL? = nil) {
        self.defaults = defaults
        let id = defaults.string(forKey: Key.installID) ?? String(UUID().uuidString.prefix(6)).lowercased()
        defaults.set(id, forKey: Key.installID)
        local = BackupFolder(directory: directory, installID: id)
        if let oldDirectory { local.moveFiles(from: oldDirectory) }
        localDate = defaults.object(forKey: Key.localDate) as? Date
        folderName = defaults.string(forKey: Key.folderName)
        folderDate = defaults.object(forKey: Key.folderDate) as? Date
        folderProblem = defaults.string(forKey: Key.folderProblem)
    }

    /// The daily copy. Does nothing when nothing changed since the last snapshot of any kind.
    func run(_ context: ModelContext) { save(.automatic, context) }

    /// The "Back Up Now" button: always writes a new snapshot, even when nothing changed.
    func backUpNow(_ context: ModelContext) { save(.manual, context) }

    /// Call right after a term's grades were locked as Final.
    func termLocked(_ context: ModelContext) { save(.termLock, context) }

    /// Call before a restore replaces everything. Throws when the copy on this iPhone can't be saved.
    func saveBeforeRestore(_ context: ModelContext) throws {
        let snapshot = try snapshot(.beforeRestore, context)
        try local.save(snapshot.data, kind: snapshot.kind, on: snapshot.date)
        saveToFolder(snapshot)
    }

    private func snapshot(_ kind: BackupFolder.Copy.Kind, _ context: ModelContext) throws -> Snapshot {
        let date = Date.now
        let data = try BackupService.export(context, at: date, defaults: defaults)
        return Snapshot(data: data, fingerprint: BackupService.fingerprint(of: data), kind: kind, date: date)
    }

    private func save(_ kind: BackupFolder.Copy.Kind, _ context: ModelContext) {
        do {
            let snapshot = try snapshot(kind, context)
            // Even when this iPhone is full, the chosen folder may still have room.
            defer { saveToFolder(snapshot) }
            if kind != .automatic || defaults.string(forKey: Key.localPrint) != snapshot.fingerprint
                || local.copies().allSatisfy(\.isBeforeRestore) {
                try local.save(snapshot.data, kind: kind, on: snapshot.date)
                defaults.set(snapshot.fingerprint, forKey: Key.localPrint)
                localDate = snapshot.date
                defaults.set(localDate, forKey: Key.localDate)
            }
            localProblem = nil
        } catch {
            localProblem = error.localizedDescription
        }
    }

    // MARK: Chosen folder

    /// `url` comes from the file picker.
    func chooseFolder(_ url: URL, context: ModelContext) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        defaults.set(try url.bookmarkData(), forKey: Key.bookmark)
        folderName = Self.name(of: url)
        defaults.set(folderName, forKey: Key.folderName)
        folderDate = nil
        setFolderProblem(nil)
        defaults.removeObject(forKey: Key.folderDate)
        defaults.removeObject(forKey: Key.folderPrint)
        run(context)
    }

    /// The top folders in the Files app have internal names on disk.
    static func name(of url: URL) -> String {
        switch url.lastPathComponent {
        case "File Provider Storage": "On My iPhone"
        case "com~apple~CloudDocs": "iCloud Drive"
        default: FileManager.default.displayName(atPath: url.path(percentEncoded: false))
        }
    }

    /// Leaves the copies already in the folder where they are.
    func forgetFolder() {
        for key in [Key.bookmark, Key.folderName, Key.folderDate, Key.folderPrint] { defaults.removeObject(forKey: key) }
        waiting = []
        folderName = nil
        folderDate = nil
        setFolderProblem(nil)
    }

    private func setFolderProblem(_ problem: String?) {
        folderProblem = problem
        defaults.set(problem, forKey: Key.folderProblem)
    }

    private func saveToFolder(_ snapshot: Snapshot) {
        guard defaults.data(forKey: Key.bookmark) != nil else { return }
        // Only the newest automatic copy matters.
        if snapshot.kind == .automatic { waiting.removeAll { $0.kind == .automatic } }
        waiting.append(snapshot)
        guard !isSavingToFolder else { return }
        isSavingToFolder = true
        let background = BackgroundTime("Folder backup")
        Task {
            while !waiting.isEmpty { await writeToFolder(waiting.removeFirst()) }
            isSavingToFolder = false
            background.end()
        }
    }

    private func writeToFolder(_ snapshot: Snapshot) async {
        guard let bookmark = defaults.data(forKey: Key.bookmark) else { return }
        let unchanged = snapshot.kind == .automatic && defaults.string(forKey: Key.folderPrint) == snapshot.fingerprint
        let installID = local.installID
        // iCloud Drive can be slow to answer, so never on the main thread.
        let result = await Task.detached { Result { try Self.write(snapshot, bookmark: bookmark, installID: installID, unchanged: unchanged) } }.value
        // Ignore the answer if another folder was picked, or none, in the meantime.
        guard defaults.data(forKey: Key.bookmark) == bookmark else { return }
        switch result {
        case .success(let outcome):
            if let renewed = outcome.renewedBookmark { defaults.set(renewed, forKey: Key.bookmark) }
            // A copy made before a restore isn't a snapshot of the data as it is now.
            if outcome.wrote && snapshot.kind != .beforeRestore {
                folderDate = snapshot.date
                defaults.set(folderDate, forKey: Key.folderDate)
                defaults.set(snapshot.fingerprint, forKey: Key.folderPrint)
            }
            setFolderProblem(nil)
        case .failure(let error):
            setFolderProblem(error.localizedDescription)
        }
    }

    private struct Outcome { var wrote: Bool; var renewedBookmark: Data? }

    nonisolated private static func write(_ snapshot: Snapshot, bookmark: Data, installID: String, unchanged: Bool) throws -> Outcome {
        var isStale = false
        let url = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Never recreate a folder that was deleted: copies would land somewhere nobody looks.
        guard (try? url.checkResourceIsReachable()) == true else { throw CocoaError(.fileNoSuchFile) }
        let folder = BackupFolder(directory: url, installID: installID)
        let renewed = isStale ? try? url.bookmarkData() : nil
        if unchanged && !folder.copies().allSatisfy(\.isBeforeRestore) { return Outcome(wrote: false, renewedBookmark: renewed) }
        try folder.save(snapshot.data, kind: snapshot.kind, on: snapshot.date)
        return Outcome(wrote: true, renewedBookmark: renewed)
    }
}

/// Keeps the app running long enough to finish a write that started as it went to the background.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in MainActor.assumeIsolated { self?.end() } }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
