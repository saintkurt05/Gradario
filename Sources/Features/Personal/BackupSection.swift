import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// "Backup & Restore" in Personal: when the last snapshots were saved, one tap to save another, and the way back.
struct BackupSection: View {
    /// Closes the whole Personal sheet after a restore, so nothing keeps showing deleted models.
    var onRestored: () -> Void
    /// The form shows the alert: a modifier on a Section repeats for each of its rows.
    @Binding var problem: String?
    @Environment(\.modelContext) private var context
    @State private var choosingFolder = false
    /// When Back Up Now was last tapped on this screen.
    @State private var requestedAt: Date?
    @AppStorage(BackupFolderPicker.isInICloudKey) private var isInICloud: Bool?
    private var backup: SnapshotBackupService { .shared }

    var body: some View {
        Section {
            if let name = backup.folderName {
                LabeledContent(folderTitle(name), value: backup.isSavingToFolder ? "Saving…" : Self.date(backup.folderDate) ?? "None yet")
            }
            LabeledContent("On this iPhone", value: Self.date(backup.localDate) ?? "None yet")
            if let cloudNote { BackupNote(text: cloudNote) }

            Button("Back Up Now", systemImage: "arrow.clockwise") {
                requestedAt = .now
                backup.backUpNow(context)
            }
            .disabled(backup.isSavingToFolder)
            if let outcome {
                BackupNote(text: outcome.text, isGood: outcome.isGood, isSpoken: requestedAt != nil).id(requestedAt)
                if outcome.needsFolder { Button("Choose folder", systemImage: "folder") { choosingFolder = true } }
            }

            NavigationLink { SnapshotsList(onRestored: onRestored) } label: { Text("Restore from Snapshot") }
            NavigationLink { BackupFolderView(onRestored: onRestored) } label: {
                LabeledContent("Backup folder", value: backup.folderName ?? "None")
            }
            .modifier(BackupFolderPicker(isPresented: $choosingFolder, problem: $problem))
        } header: {
            Text("Backup & Restore")
        } footer: {
            Text("Also saves when you leave the app, if something changed.")
        }
    }

    static func date(_ date: Date?) -> String? {
        date.map { "\(Fmt.day($0)), \($0.formatted(date: .omitted, time: .shortened))" }
    }

    private func folderTitle(_ name: String) -> String {
        isInICloud == true && name != "iCloud Drive" ? "iCloud Drive, “\(name)”" : "In “\(name)”"
    }

    /// Set while nothing goes to iCloud Drive. An older choice of folder may be unknown: then it says nothing.
    private var cloudNote: String? {
        guard let name = backup.folderName else { return "Nothing goes to iCloud Drive yet. Choose a backup folder to change that." }
        return isInICloud == false && backup.folderProblem == nil ? "“\(name)” isn't in iCloud Drive, so nothing goes to iCloud." : nil
    }

    /// One message for how the last backup went: a problem until it is solved, or what was written since the tap.
    private var outcome: (text: String, isGood: Bool, needsFolder: Bool)? {
        // The answer to this tap isn't known yet.
        if requestedAt != nil, backup.isSavingToFolder { return nil }
        let name = backup.folderName ?? ""
        switch (backup.localProblem, backup.folderProblem) {
        case (let reason?, _?): return ("The last snapshot wasn't saved on this iPhone or in “\(name)”. \(reason)", false, true)
        case (let reason?, nil): return ("The last snapshot wasn't saved on this iPhone. \(reason)", false, false)
        case (nil, let reason?): return ("Snapshots aren't reaching “\(name)”. \(reason)", false, true)
        case (nil, nil):
            guard let requestedAt, let onPhone = backup.localDate, onPhone >= requestedAt else { return nil }
            let isInFolder = backup.folderName != nil && (backup.folderDate ?? .distantPast) >= requestedAt
            return (isInFolder ? "Backed up in “\(name)” and on this iPhone." : "Backed up on this iPhone.", true, false)
        }
    }
}

/// A line with a symbol. Spoken as well when it answers a tap on Back Up Now.
private struct BackupNote: View {
    var text: String
    var isGood = false
    var isSpoken = false

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(isGood ? Color.green : Color.orange)
        }
        .font(.subheadline)
        .onChange(of: text, initial: true) { if isSpoken { AccessibilityNotification.Announcement(text).post() } }
    }
}

/// The folder picker behind every "Choose folder" button.
private struct BackupFolderPicker: ViewModifier {
    /// Whether the chosen folder is in iCloud Drive, noted when it is picked. Missing if it was picked before the app noted this.
    static let isInICloudKey = "backup.folderIsInICloud"

    @Binding var isPresented: Bool
    @Binding var problem: String?
    @Environment(\.modelContext) private var context
    @AppStorage(BackupFolderPicker.isInICloudKey) private var isInICloud: Bool?

    func body(content: Content) -> some View {
        content.fileImporter(isPresented: $isPresented, allowedContentTypes: [.folder]) { result in
            do {
                let url = try result.get()
                try SnapshotBackupService.shared.chooseFolder(url, context: context)
                // iCloud Drive and the iCloud folders of other apps live in "Mobile Documents".
                isInICloud = url.pathComponents.contains("Mobile Documents")
            } catch {
                problem = "This folder can't be used. Choose another one. \(error.localizedDescription)"
            }
        }
    }
}

/// The folder that takes snapshots off this iPhone, and the manual way below it.
private struct BackupFolderView: View {
    var onRestored: () -> Void
    @State private var choosingFolder = false
    @State private var problem: String?
    @AppStorage(BackupFolderPicker.isInICloudKey) private var isInICloud: Bool?
    private var backup: SnapshotBackupService { .shared }

    var body: some View {
        Form {
            Section {
                if let name = backup.folderName { LabeledContent("Folder", value: name) }
                Button(backup.folderName == nil ? "Choose folder" : "Choose another folder", systemImage: "folder") { choosingFolder = true }
                    .modifier(BackupFolderPicker(isPresented: $choosingFolder, problem: $problem))
                if backup.folderName != nil {
                    Button("Stop using this folder", systemImage: "xmark") {
                        backup.forgetFolder()
                        isInICloud = nil
                    }
                }
            } footer: {
                Text(backup.folderName == nil
                     ? "Tap iCloud Drive, open or make a folder, then tap Open. Snapshots there stay safe if you delete the app or lose this iPhone."
                     : "If you stop using it, the snapshots already in the folder stay there.")
            }
            Section {
                NavigationLink { BackupFileView(onRestored: onRestored) } label: { Text("Export or import a file") }
            }
        }
        .navigationTitle("Backup folder")
        .navigationBarTitleDisplayMode(.inline)
        .homeTasksAlert("Backup problem", message: $problem)
    }
}

/// The snapshots on this iPhone, newest first. Tapping one shows what it holds before anything is replaced.
private struct SnapshotsList: View {
    var onRestored: () -> Void
    @State private var snapshots: [BackupFolder.Copy] = []
    @State private var pendingImport: BackupImport?
    @State private var choosingFile = false
    @State private var problem: String?
    /// The app saves a snapshot at its first launch, so this is said below a filled list too.
    private static let elsewhere = "Snapshots from an earlier install or another iPhone aren't in this list. Look for them in your backup folder."

    var body: some View {
        List {
            if !snapshots.isEmpty {
                Section {
                    ForEach(snapshots) { row($0) }
                } footer: {
                    Text("Keeps the last \(BackupFolder.automaticLimit) automatic snapshots, one a day.")
                }
                Section {
                    Button("Import a file", systemImage: "square.and.arrow.down") { choosingFile = true }
                } footer: {
                    Text(Self.elsewhere)
                }
            }
        }
        .overlay {
            if snapshots.isEmpty {
                ContentUnavailableView {
                    Label("No snapshots on this iPhone", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text(Self.elsewhere)
                } actions: {
                    Button("Import a file") { choosingFile = true }
                }
            }
        }
        .navigationTitle("Restore from Snapshot")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { snapshots = SnapshotBackupService.shared.local.copies() }
        .backupFileImporter(isPresented: $choosingFile, item: $pendingImport, problem: $problem)
        .navigationDestination(item: $pendingImport) { RestoreBackupView(item: $0, onRestored: onRestored) }
        .homeTasksAlert("Backup problem", message: $problem)
    }

    private func row(_ copy: BackupFolder.Copy) -> some View {
        Button { open(copy) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(BackupSection.date(copy.savedAt) ?? copy.id)
                Text(word(for: copy.kind)).font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows what this snapshot holds")
    }

    private func word(for kind: BackupFolder.Copy.Kind) -> String {
        switch kind {
        case .automatic: "Automatic"
        case .termLock: "Term finished"
        case .manual: "Backed up by you"
        case .beforeRestore: "Before a restore"
        }
    }

    private func open(_ copy: BackupFolder.Copy) {
        do { pendingImport = try BackupImport(contentsOf: copy.url) } catch { problem = "This snapshot can't be opened. \(error.localizedDescription)" }
    }
}
