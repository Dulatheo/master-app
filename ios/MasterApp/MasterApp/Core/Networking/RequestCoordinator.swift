import Foundation

/// The app-wide request rules every feature goes through: one save at a time with
/// the UI held busy, reads that wait for a save and can never undo it, responses
/// from an earlier session dropped, and a 401 signing the master out.
/// Implemented by `AuthSession`.
@MainActor
protocol RequestCoordinator: AnyObject {
    /// True while a save (or a held check) runs and the UI is disabled.
    var isBusy: Bool { get }
    /// Holds the busy lock around [work] without a save's bookkeeping: no revision bump, no error
    /// reset, no pause. The lock is released when [work] returns or throws.
    func hold<T>(_ work: () async throws -> T) async throws -> T
    /// A screen read. Waits for a running save; a response made stale by a save,
    /// a newer read of the same path or another session throws `CancellationError`.
    func read<T: Decodable>(_ path: String) async throws -> T
    /// Runs one save. False when another save is running or this one failed;
    /// the failure is then in the shared error alert.
    func write(_ work: () async throws -> Void) async -> Bool
    /// After a confirmed save: re-reads Home and the open screens. A failure only
    /// shows the "saved, but not refreshed" warning, never a save error.
    func refreshAfterSave() async
    /// Shows a failed read in the shared error alert.
    func report(_ error: Error)
}
