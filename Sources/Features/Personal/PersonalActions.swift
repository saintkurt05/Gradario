import Foundation

extension Notification.Name {
    /// Posted right after a backup replaced every model. Screens that hold a model object must drop it.
    static let trackerDataRestored = Notification.Name("trackerDataRestored")
}
