import Foundation

/// When the WhatsApp reminder goes out (`GET/PUT /v1/reminder-settings`, `backend/src/reminder-settings.ts`).
/// The master's default lives in the booking settings; a booking may pick another. Android has the same.
enum ReminderLead: String, Codable, CaseIterable, Identifiable {
    case hours1, hours2, hours3, morning, evening, day
    var id: String { rawValue }
    var title: String { L("reminderLead.\(rawValue)") }
}

struct ReminderSettings: Codable, Equatable { var lead: ReminderLead }

@MainActor
protocol ReminderSettingsRepository: AnyObject {
    func load() async throws -> ReminderSettings
    /// Callers wrap it in `RequestCoordinator.write`.
    func save(_ settings: ReminderSettings) async throws -> ReminderSettings
}

final class BackendReminderSettingsRepository: ReminderSettingsRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    func load() async throws -> ReminderSettings { try await requests.read("reminder-settings") }
    func save(_ settings: ReminderSettings) async throws -> ReminderSettings {
        try await backend.send("reminder-settings", method: "PUT", body: settings)
    }
}

final class MockReminderSettingsRepository: ReminderSettingsRepository {
    private var stored = ReminderSettings(lead: .hours2)
    func load() async throws -> ReminderSettings { stored }
    func save(_ settings: ReminderSettings) async throws -> ReminderSettings { stored = settings; return settings }
}

/// The master's default reminder time, for the booking settings and the new booking sheet.
@MainActor
final class ReminderSettingsStore: ObservableObject {
    /// Two hours before until the server's value arrives, as the server assumes.
    @Published private(set) var lead: ReminderLead = .hours2
    @Published private(set) var isLoaded = false
    private let repository: ReminderSettingsRepository
    private unowned let requests: RequestCoordinator

    init(repository: ReminderSettingsRepository, requests: RequestCoordinator) {
        self.repository = repository
        self.requests = requests
    }

    /// Reads the server's value afresh. The previous value is dropped first, so one of an earlier session
    /// (another master) is never shown or edited, even when this read fails.
    func load() async {
        lead = .hours2
        isLoaded = false
        guard let loaded = try? await repository.load() else { return }
        lead = loaded.lead
        isLoaded = true
    }

    /// False when the save failed; the error is in the shared alert.
    func save(_ next: ReminderLead) async -> Bool {
        await requests.write {
            let saved = try await self.repository.save(ReminderSettings(lead: next))
            self.lead = saved.lead
            self.isLoaded = true
        }
    }
}
