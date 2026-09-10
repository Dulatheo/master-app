import SwiftUI

/// Selectable rounded chip used for experience/duration options, weekday
/// pickers, and filter chips. Selected state is brand green on white text,
/// unselected is a light grey pill.
struct PillChip: View {
    let title: String
    let isSelected: Bool
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundColor(isSelected ? .white : AppColor.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(isSelected ? AppColor.brand : AppColor.screenBackground)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }
}
