import SwiftUI

/// Chrome wrapper for bottom sheets (specialization picker, service
/// picker, custom-value entry): drag handle, title, optional subtitle.
struct BottomSheetContainer<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    private let content: () -> Content

    init(title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(Color(hex: 0xD6DEE2))
                .frame(width: 36, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
                .padding(.bottom, 16)

            Text(title)
                .font(AppFont.sheetTitle)
                .foregroundColor(AppColor.ink)

            if let subtitle {
                Text(subtitle)
                    .font(AppFont.bodySmall)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 4)
            }

            content()
                .padding(.top, 18)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, Spacing.xl)
        .background(
            Color.white.clipShape(RoundedCorner(radius: Radius.sheetTop, corners: [.topLeft, .topRight]))
        )
    }
}

/// Selectable row used inside picker sheets (specialization / service lists).
struct SheetOptionRow: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(AppFont.rowTitle)
                    .foregroundColor(isSelected ? AppColor.brandTintText : AppColor.ink)
                Spacer()
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(isSelected ? AppColor.brand : .clear)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(isSelected ? AppColor.brandTint : Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}
