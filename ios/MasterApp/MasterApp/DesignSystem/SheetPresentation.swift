import SwiftUI

extension View {
    /// Standard chrome for every `.sheet` in the app: an opaque white
    /// background and our own corner radius. Without this, the system
    /// default presentation background is a translucent material (more so
    /// since iOS 26's "Liquid Glass" redesign), which shows the dimmed
    /// content behind it through the sheet -- reads as a rendering glitch
    /// against this app's flat, opaque design language.
    func appSheetStyle(showDragIndicator: Bool = true) -> some View {
        self
            .presentationDragIndicator(showDragIndicator ? .visible : .hidden)
            .presentationBackground(Color.white)
            .presentationCornerRadius(Radius.sheetTop)
    }
}
