import SwiftData

extension ModelContext {
    /// Runs `changes` and saves, all or nothing. Edits already pending are saved first, so a
    /// failure only undoes `changes` and never something typed earlier.
    func commit<T>(_ changes: () throws -> T) throws -> T {
        try save()
        do {
            let result = try changes()
            try save()
            return result
        } catch {
            rollback()
            throw error
        }
    }
}
