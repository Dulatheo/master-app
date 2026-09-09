import SwiftUI
import UIKit

/// Displays a client's note on an appointment. Notes begin at two lines;
/// `More` is offered only when the note's full layout is taller than that
/// two-line version. Expanding the note naturally increases its card's height.
struct AppointmentAdditionalInfoView: View {
    let text: String

    @State private var isExpanded = false
    @State private var textWidth: CGFloat = .zero

    private var isTruncated: Bool {
        guard textWidth > 0 else { return false }

        let font = UIFont.systemFont(ofSize: 12, weight: .medium)
        let textHeight = (text as NSString).boundingRect(
            with: CGSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).height

        return textHeight > font.lineHeight * 2 + 0.5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Strings.Appointment.additionalInfo.uppercased())
                .font(.system(size: 10.5, weight: .semibold))
                .tracking(0.5)
                .foregroundColor(AppColor.textMuted)

            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(AppColor.textSecondary)
                .lineLimit(isExpanded ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)

            if isTruncated && !isExpanded {
                Button(Strings.Appointment.more) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isExpanded = true
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(AppColor.brand)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { textWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { textWidth = $0 }
            }
        )
    }
}
