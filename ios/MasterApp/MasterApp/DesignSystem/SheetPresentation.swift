import SwiftUI
import UIKit

/// Fitted heights for picker / form bottom sheets. System `.medium` /
/// `.large` detents leave a large empty band under short lists; we size
/// the sheet to title + rows + paddings instead, and still present it
/// with `.sheet` so the navigation is a native sheet.
enum AppSheetHeight {
    /// `SheetOptionRow` chrome: 14pt vertical padding each side + ~20pt line.
    static let row: CGFloat = 48
    static let rowSpacing: CGFloat = Spacing.sm

    static let titleTop: CGFloat = 20
    static let title: CGFloat = 22
    static let subtitleTop: CGFloat = 4
    static let subtitle: CGFloat = 16
    static let contentTop: CGFloat = 18
    static let bottomPadding: CGFloat = Spacing.xl
    static let dragIndicator: CGFloat = 16

    static let field: CGFloat = 54
    static let button: CGFloat = 48
    static let stackSpacing: CGFloat = Spacing.base
    static let qrImage: CGFloat = 220
    static let qrImagePadding: CGFloat = Spacing.base
    static let caption: CGFloat = 18

    static func chrome(hasSubtitle: Bool) -> CGFloat {
        dragIndicator
            + titleTop + title
            + (hasSubtitle ? subtitleTop + subtitle : 0)
            + contentTop
            + bottomPadding
    }

    /// Option list (specialization, service, client, …). `extraRows` covers
    /// trailing actions like "Add custom".
    static func optionList(rows: Int, hasSubtitle: Bool = false, extraRows: Int = 0) -> CGFloat {
        let count = max(rows + extraRows, 1)
        let list = CGFloat(count) * row + CGFloat(max(count - 1, 0)) * rowSpacing
        return fitted(chrome(hasSubtitle: hasSubtitle) + list)
    }

    static var customValue: CGFloat {
        fitted(chrome(hasSubtitle: false) + field + stackSpacing + button)
    }

    static var qrCode: CGFloat {
        fitted(
            chrome(hasSubtitle: false)
                + qrImage + (qrImagePadding * 2)
                + stackSpacing
                + caption
        )
    }

    static let timeWheel: CGFloat = 216
    static let fieldChip: CGFloat = 72

    static var dateWheel: CGFloat {
        fitted(chrome(hasSubtitle: false) + timeWheel + stackSpacing + button)
    }

    static var timeRange: CGFloat {
        fitted(chrome(hasSubtitle: false) + fieldChip + stackSpacing + timeWheel + stackSpacing + button)
    }

    static var durationPicker: CGFloat {
        fitted(chrome(hasSubtitle: false) + 16 + Spacing.sm + timeWheel + stackSpacing + button)
    }

    /// Graphical calendars collapse if given less than ~70% of the screen.
    static var graphicalCalendar: CGFloat {
        fitted(UIScreen.main.bounds.height * 0.72)
    }

    /// Custom calendar: header, six week rows, and a confirmation button.
    static var calendarPicker: CGFloat {
        fitted(530)
    }

    private static func fitted(_ height: CGFloat) -> CGFloat {
        min(height, UIScreen.main.bounds.height * 0.85)
    }
}

extension View {
    /// Opaque white sheet chrome. Pass a fitted `height` for picker sheets
    /// so the card hugs its rows instead of opening at `.medium`/`.large`.
    func appSheetStyle(height: CGFloat, showDragIndicator: Bool = true) -> some View {
        self
            .preferredColorScheme(.light)
            .presentationDetents([.height(height)])
            .presentationDragIndicator(showDragIndicator ? .visible : .hidden)
            .presentationBackground(Color.white)
            .presentationCornerRadius(Radius.sheetTop)
    }

    /// System-sized sheet (Add Service and similar full forms).
    func appSheetStyle(showDragIndicator: Bool = true) -> some View {
        self
            .preferredColorScheme(.light)
            .presentationDragIndicator(showDragIndicator ? .visible : .hidden)
            .presentationBackground(Color.white)
            .presentationCornerRadius(Radius.sheetTop)
    }
}
