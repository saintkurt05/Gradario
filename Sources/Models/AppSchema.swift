import Foundation
import SwiftData

/// Version 1 of the store. Before changing a model in a way SwiftData can't infer (renames, type
/// changes), copy the old models into this enum and add a migration stage to `AppMigrationPlan`.
enum SchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)
    static var models: [any PersistentModel.Type] {
        [Term.self, Course.self, ScheduleSlot.self, GradeComponent.self, GradeCutoff.self,
         TaskItem.self, HabitRule.self]
    }
}

enum AppMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

enum AppStore {
    static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, migrationPlan: AppMigrationPlan.self, configurations: config)
    }
}

/// UserDefaults keys. Everything here is included in the JSON backup.
enum SettingsKey {
    static let userName = "userName"              // String, default "Kurt"
}
