// The command-line state tests do not host UIKit windows or haptics.
// Production uses DesignSystem/SuccessBanner.swift, compiled by the iOS target.
@MainActor
enum SuccessBanner {
    static func show(_ text: String) {}
}
