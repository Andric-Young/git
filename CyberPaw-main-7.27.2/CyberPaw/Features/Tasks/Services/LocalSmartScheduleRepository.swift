import Foundation

final class LocalSmartScheduleRepository: SmartScheduleRepository {
    private let storage: FileStorageStore
    private let key = "smart_schedule"

    init(storage: FileStorageStore) {
        self.storage = storage
    }

    func fetchPlan() async throws -> SmartSchedulePlan? {
        try storage.load(
            Optional<SmartSchedulePlan>.self,
            key: key,
            default: nil
        )
    }

    func savePlan(_ plan: SmartSchedulePlan) async throws {
        try storage.save(Optional(plan), key: key)
    }
}
