import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct BackupShareItem: Identifiable {
    var url: URL
    var id: URL { url }
}

/// A backup that was read and checked but not restored yet.
struct BackupImport: Identifiable, Hashable {
    var id = UUID()
    var data: Data
    var preview: BackupPreview
    static func == (a: BackupImport, b: BackupImport) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension BackupImport {
    /// Works for a file from the picker and for the app's own snapshots.
    @MainActor init(contentsOf url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        self.init(data: data, preview: try BackupService.preview(data))
    }
}

extension View {
    /// The file picker of every "Import a file" button. A good file goes to `item`, for the preview.
    @MainActor func backupFileImporter(isPresented: Binding<Bool>, item: Binding<BackupImport?>, problem: Binding<String?>) -> some View {
        fileImporter(isPresented: isPresented, allowedContentTypes: [.json]) { result in
            do { item.wrappedValue = try BackupImport(contentsOf: try result.get()) } catch {
                problem.wrappedValue = "This file can't be imported. \(error.localizedDescription)"
            }
        }
    }
}

/// When a backup last left the app. Kept on this phone only, not in the backup file.
enum BackupLog { static let key = "personal.lastBackupAt" }

/// The system share sheet, shown after the file exists (ShareLink would need it up front).
struct BackupShareSheet: UIViewControllerRepresentable {
    var url: URL
    /// Called after the file was saved or sent, not when the sheet is cancelled.
    var onShared: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            guard completed else { return }
            UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: BackupLog.key)
            onShared()
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// "Export or import a file": one to send or keep anywhere, or one to restore from.
struct BackupFileView: View {
    /// Closes the whole Personal sheet after a restore.
    var onRestored: () -> Void
    @Environment(\.modelContext) private var context
    @State private var pendingImport: BackupImport?
    @State private var share: BackupShareItem?
    @State private var choosingFile = false
    @State private var problem: String?
    @AppStorage(BackupLog.key) private var lastBackup = 0.0

    var body: some View {
        Form {
            Section {
                Button("Export a file", systemImage: "square.and.arrow.up", action: export)
                    .sheet(item: $share) { BackupShareSheet(url: $0.url) { share = nil }.presentationDetents([.medium, .large]) }
                LabeledContent("Last export", value: lastBackup > 0 ? Fmt.day(Date(timeIntervalSince1970: lastBackup)) : "Never")
            } footer: {
                Text("Saves everything in one file that you can send or keep anywhere.")
            }
            Section {
                Button("Import a file", systemImage: "square.and.arrow.down") { choosingFile = true }
                    .backupFileImporter(isPresented: $choosingFile, item: $pendingImport, problem: $problem)
            } footer: {
                Text("Works with an exported file or a snapshot in your backup folder. You see what it holds before anything is replaced.")
            }
        }
        .navigationTitle("Export or import a file")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $pendingImport) { RestoreBackupView(item: $0, onRestored: onRestored) }
        .homeTasksAlert("Backup problem", message: $problem)
    }

    private func export() {
        do { share = BackupShareItem(url: try BackupService.exportFile(context)) } catch {
            problem = "The backup wasn't created. \(error.localizedDescription)"
        }
    }
}

/// Shows what a backup holds before it replaces everything.
struct RestoreBackupView: View {
    var item: BackupImport
    /// Closes the whole Personal sheet, so nothing keeps showing deleted models.
    var onRestored: () -> Void
    @Environment(\.modelContext) private var context
    @State private var share: BackupShareItem?
    @State private var asking = false
    /// Grade screenshots in the app now, counted when Replace everything is tapped.
    @State private var currentReceipts = 0
    @State private var isRestoring = false
    @State private var restored = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section("This backup") {
                LabeledContent("Created", value: item.preview.exportedAt.formatted(date: .abbreviated, time: .shortened))
                if let code = item.preview.activeTermCode { LabeledContent("Current term", value: code) }
                LabeledContent("Terms", value: "\(item.preview.termCount)")
                LabeledContent("Courses", value: "\(item.preview.courseCount)")
                LabeledContent("Tasks", value: "\(item.preview.taskCount)")
                LabeledContent("Grade screenshots", value: "\(item.preview.receiptCount)")
            }
            Section {
                Button("Export a file first", systemImage: "square.and.arrow.up", action: export)
                    .sheet(item: $share) { BackupShareSheet(url: $0.url) { share = nil }.presentationDetents([.medium, .large]) }
            } footer: {
                Text("Restoring replaces everything in the app with this backup. What you have now is saved first, on this iPhone, under Restore from Snapshot.\n\nEvents in iOS Calendar aren't changed by a restore.")
            }
            Section {
                Button("Replace everything", role: .destructive) {
                    currentReceipts = (try? context.fetch(FetchDescriptor<Term>()))?.filter { $0.officialReceiptImageData != nil }.count ?? 0
                    asking = true
                }
                    .frame(maxWidth: .infinity)
                    .confirmationDialog("Replace all data in the app?", isPresented: $asking, titleVisibility: .visible) {
                        Button("Replace everything", role: .destructive, action: restore)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(confirmation)
                    }
            }
        }
        .disabled(isRestoring)
        .navigationTitle("Restore backup")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(isRestoring)
        .interactiveDismissDisabled(isRestoring)
        .homeTasksAlert("Backup problem", message: $problem)
        .alert("Backup restored", isPresented: $restored) {
            Button("Done", action: onRestored)
        } message: {
            Text("The app now has the data from \(item.preview.exportedAt.formatted(date: .abbreviated, time: .shortened)).")
        }
    }

    private var confirmation: String {
        let copy = "A copy of your current data is kept on this iPhone first."
        let count = item.preview.receiptCount
        guard count < currentReceipts else { return copy }
        return "This backup has \(count == 0 ? "no" : "only \(count)") grade \(count == 1 ? "screenshot" : "screenshots"). The app has \(currentReceipts) now. \(copy)"
    }

    private func export() {
        do { share = BackupShareItem(url: try BackupService.exportFile(context)) } catch {
            problem = "The backup wasn't created. \(error.localizedDescription)"
        }
    }

    private func restore() {
        isRestoring = true
        do { try SnapshotBackupService.shared.saveBeforeRestore(context) } catch {
            isRestoring = false
            problem = "Nothing was changed, because your current data couldn't be copied first. \(error.localizedDescription)"
            return
        }
        Task {
            do {
                try await RestoreGate.shared.whileClosed {
                    try BackupService.restore(item.data, context: context)
                    NotificationCenter.default.post(name: .trackerDataRestored, object: nil)
                }
                restored = true
            } catch {
                isRestoring = false
                problem = "The backup wasn't restored. \(error.localizedDescription)"
            }
        }
    }
}
