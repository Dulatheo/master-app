import Combine
import Foundation

/// One client's card: the live roster row, its totals, and the client's own saves.
/// The visits, the next booking and the history filters come from BookingsStore; "Repeat" and
/// "Book" go to NewAppointmentStore.
@MainActor
final class ClientDetailViewModel: ObservableObject {
    let store: ClientsStore
    private let bookings: BookingsStore
    private let initialClient: Client
    private var storeChanges: AnyCancellable?
    private var bookingsChanges: AnyCancellable?

    init(client: Client, store: ClientsStore, bookings: BookingsStore) {
        initialClient = client
        self.store = store
        self.bookings = bookings
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        bookingsChanges = bookings.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    // MARK: Visits

    /// The card's next visit if it is still active, else the client's earliest active future booking.
    var nextBooking: Booking? {
        if let next = card?.next, let booking = bookings.booking(id: next.id),
           !bookings.cancelledAppointmentIDs.contains(booking.id) { return booking }
        return bookings.bookings
            .filter { $0.clientPhone == client.phone && $0.end > Date() && bookings.appointmentStatus($0).isOff == false }
            .min { $0.start < $1.start }
    }

    /// Past visits: completed, missed, and cancellations whose time has come; newest first.
    var pastVisits: [Booking] {
        bookings.bookings
            .filter { $0.clientPhone == client.phone && !$0.isPending }
            .filter { booking in
                switch bookings.appointmentStatus(booking) {
                case .done, .noShow: return true
                case .cancelled: return booking.start <= Date()
                default: return false
                }
            }
            .sorted { $0.start > $1.start }
    }

    func status(_ booking: Booking) -> AppointmentStatus { bookings.appointmentStatus(booking) }

    func matches(_ booking: Booking, _ filter: ClientVisitFilter) -> Bool {
        switch filter {
        case .all: return true
        case .cancelled: return status(booking) == .cancelled
        case .noShow: return status(booking) == .noShow
        case .notes: return !booking.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    func loadVisits() async { await bookings.loadClientVisits(client.id) }

    // MARK: Card

    /// The roster's current row, so a save or refresh shows up immediately.
    var client: Client { store.clients.first { $0.id == initialClient.id } ?? initialClient }
    var card: ClientCardPage? { store.card?.client.id == client.id ? store.card : nil }
    /// Edits need the server; the mock session only shows the card.
    var canEdit: Bool { store.isRemote }
    var note: String { (card?.client.note ?? client.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    func loadCard() async { await store.loadCard(client.id) }

    func setBlocked(_ blocked: Bool) async -> Bool { await store.setBlocked(client, blocked) }

    func delete() async -> Bool { await store.delete(client) }

    func saveNote(_ text: String) async -> Bool {
        await store.update(client, name: client.name, phone: client.phone, note: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func saveDetails(name: String, phone: String, note: String) async -> Bool {
        await store.update(client, name: name.trimmingCharacters(in: .whitespacesAndNewlines), phone: BackendContact.normalizedPhone(phone),
                           note: note.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func saveDiscount(_ discount: ClientDiscount?) async -> Bool { await store.setDiscount(client, discount) }
}

/// Which past visits the client card lists.
enum ClientVisitFilter { case all, cancelled, noShow, notes }
