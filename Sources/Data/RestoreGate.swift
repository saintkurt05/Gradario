import SwiftUI

/// Takes the tabs' screens down while a restore replaces every model, and puts them back afterwards.
///
/// SwiftUI can run a closure inside a screen (a list row, a `ScrollViewReader`) again without running the `body` that
/// checked `isLive`. Reading a list, image or relationship of a deleted model there crashes the app, so during a
/// restore no such screen may exist. Navigation paths and filters live outside the gate and survive a failed restore.
@MainActor @Observable
final class RestoreGate {
    static let shared = RestoreGate()

    private(set) var isClosed = false
    /// Tab contents that still exist, visible or not.
    @ObservationIgnored fileprivate(set) var openScreens = 0

    /// Runs `work` once every gated screen is gone. Reopens the gate whether or not it throws.
    func whileClosed(_ work: () throws -> Void) async throws {
        isClosed = true
        defer { isClosed = false }
        // Normally one frame. The limit only keeps a screen that never leaves from blocking the restore for good.
        let deadline = ContinuousClock.now + .seconds(2)
        repeat { try? await Task.sleep(for: .milliseconds(30)) } while openScreens > 0 && ContinuousClock.now < deadline
        try work()
    }
}

/// Wrap a tab's whole `NavigationStack` in this, and keep the state that should survive outside it.
struct RestoreGated<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        // A real container, so a sheet attached to this view stays up while the content is gone.
        ZStack {
            if RestoreGate.shared.isClosed {
                Color(.systemGroupedBackground).ignoresSafeArea()
            } else {
                Counted(content: content)
            }
        }
    }

    private struct Counted: View {
        var content: () -> Content
        @StateObject private var token = GateToken()
        var body: some View { content() }
    }
}

/// Lives exactly as long as the gated content.
@MainActor
private final class GateToken: ObservableObject {
    init() { RestoreGate.shared.openScreens += 1 }
    deinit { Task { @MainActor in RestoreGate.shared.openScreens -= 1 } }
}
