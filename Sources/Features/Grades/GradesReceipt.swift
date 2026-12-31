import ImageIO
import PhotosUI
import SwiftUI

/// Loads a picked photo and shrinks it. A class, so a slow iCloud photo keeps loading while its row is off screen.
@MainActor @Observable
final class GradesReceiptImporter {
    private static var byTerm: [UUID: GradesReceiptImporter] = [:]
    /// The term page's importer. Outlives the page, so coming back shows a load that is still running, or why it failed.
    static func shared(for termID: UUID) -> GradesReceiptImporter {
        if let known = byTerm[termID] { return known }
        let new = GradesReceiptImporter()
        byTerm[termID] = new
        return new
    }

    private(set) var isLoading = false
    /// Why the last pick, save or removal failed.
    private(set) var problem: String?
    /// Ready to save. Only the Finish wizard leaves it here for a while.
    var picked: Data?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var loadID: UUID?
    /// The last load was stopped before it ended.
    @ObservationIgnored private(set) var wasCancelled = false
    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []

    /// `completion` runs only when the photo is ready and the load wasn't cancelled.
    func load(_ item: PhotosPickerItem, completion: @escaping @MainActor (Data) -> Void) {
        cancel()
        wasCancelled = false
        problem = nil
        isLoading = true
        let id = UUID()
        loadID = id
        task = Task {
            var image: Data?, failure: String?
            do {
                if let data = try await item.loadTransferable(type: Data.self) {
                    image = try? await Task.detached(priority: .userInitiated) { try ReceiptImage.prepared(from: data) }.value
                }
                if image == nil { failure = "That photo couldn't be read. Choose another one." }
            } catch {
                failure = "Couldn't load that photo. Check your internet connection if it's in iCloud, then try again."
            }
            guard loadID == id else { return }
            if let image {
                completion(image)
            } else if let failure {
                report(picked == nil ? failure : failure + " The one you chose before is kept.")
            }
            stop()
        }
    }

    /// Photos may finish loading anyway, so a cancelled load is also ignored by its ID.
    func cancel() {
        guard isLoading else { return }
        wasCancelled = true
        task?.cancel()
        stop()
    }

    private func stop() {
        loadID = nil
        isLoading = false
        waiters.forEach { $0.resume() }
        waiters = []
    }

    /// Waits until a running load ends or is cancelled. Doesn't wait for Photos to notice the cancel.
    func settle() async {
        if isLoading { await withCheckedContinuation { waiters.append($0) } }
    }

    func clearProblem() { problem = nil }

    func report(_ message: String) {
        problem = message
        AccessibilityNotification.Announcement(message).post()
    }
}

/// One quiet row: attach a screenshot, or see, replace and remove the one shown.
struct GradesReceiptRow: View {
    var image: Data?
    /// The image shown is stored in the term, so replacing or removing it asks first.
    var isSaved: Bool
    var detail: String?
    var viewerCaption: String
    var termCode: String
    var importer: GradesReceiptImporter
    var removeTitle = "Remove"
    var onPick: (PhotosPickerItem) -> Void
    var onRemove: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsPicker = false
    @State private var isConfirmingReplace = false
    @State private var isConfirmingRemove = false
    @State private var viewed: GradesReceiptViewer.Item?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if importer.isLoading {
                loading
            } else if let image {
                HStack(spacing: 8) {
                    preview(image)
                    menu
                }
            } else {
                Button { showsPicker = true } label: {
                    Label("Attach Official Grade Screenshot", systemImage: "photo.badge.plus")
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
            }
            if let problem = importer.problem {
                Label {
                    Text(problem)
                } icon: {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityHidden(true)
                }
                .font(.subheadline)
            }
        }
        // Without this, a tap anywhere in the row would press every button in it.
        .buttonStyle(.borderless)
        .photosPicker(isPresented: $showsPicker,
                      selection: Binding(get: { nil }, set: { if let item = $0 { onPick(item) } }),
                      matching: .images)
        .fullScreenCover(item: $viewed) { GradesReceiptViewer(item: $0) }
    }

    private var loading: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            ProgressView()
            Text("Getting the screenshot…")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { importer.cancel() } label: {
                Text("Cancel").frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
        }
    }

    private func preview(_ image: Data) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return Button {
            viewed = .init(image: image, caption: viewerCaption, termCode: termCode)
        } label: {
            layout {
                GradesReceiptThumbnail(image: image)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Official grade screenshot")
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                }
                .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .tint(.primary)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens it full screen")
    }

    private var menu: some View {
        Menu {
            Button(isSaved ? "Replace" : "Choose another", systemImage: "photo") {
                if isSaved { isConfirmingReplace = true } else { showsPicker = true }
            }
            if let onRemove {
                Button(removeTitle, systemImage: isSaved ? "trash" : "xmark", role: isSaved ? .destructive : nil) {
                    if isSaved { isConfirmingRemove = true } else { onRemove() }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).contentShape(.rect)
        }
        .accessibilityLabel("Screenshot options")
        .confirmationDialog("Replace the \(termCode) screenshot?", isPresented: $isConfirmingReplace, titleVisibility: .visible) {
            Button("Choose a new one") { showsPicker = true }
        } message: {
            Text("The current one is kept until the new one is saved.")
        }
        .confirmationDialog("Remove the \(termCode) screenshot?", isPresented: $isConfirmingRemove, titleVisibility: .visible) {
            Button("Remove screenshot", role: .destructive) { onRemove?() }
        } message: {
            Text("It's deleted from Gradario. Your grades and your photo library stay as they are.")
        }
    }
}

private struct GradesReceiptThumbnail: View {
    var image: Data
    @State private var thumbnail: UIImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        ZStack {
            Color(.tertiarySystemFill)
            if let thumbnail {
                Image(uiImage: thumbnail).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        // Most grade screenshots are white, like the row behind them.
        .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(.separator), lineWidth: 1 / displayScale) }
        .accessibilityHidden(true)
        .task(id: image) {
            let made = await Task.detached { [image] in Self.make(from: image) }.value
            if !Task.isCancelled { thumbnail = made }
        }
    }

    /// Reads a small version only, never the full image.
    nonisolated private static func make(from data: Data) -> UIImage? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        return UIImage(cgImage: image)
    }
}

extension Term {
    var gradesReceiptAdded: String? {
        officialReceiptAddedAt.map { "Added \($0.formatted(.dateTime.month(.abbreviated).day().year()))" }
    }
    /// "Verified Final" needs a finished term, every course graded Final and a known finish date.
    @MainActor var gradesReceiptCaption: String {
        let graded = courses.filter(\.isLive)
        guard status == .archived, !graded.isEmpty, graded.allSatisfy({ $0.gradeStatus == .final }),
              let finishedAt, finishedAt > TermService.unknownFinish else {
            return gradesReceiptAdded ?? "Official grade screenshot"
        }
        return "Verified Final • \(finishedAt.formatted(.dateTime.month(.abbreviated).year()))"
    }
}
