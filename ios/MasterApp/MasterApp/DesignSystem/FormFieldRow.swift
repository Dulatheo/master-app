import SwiftUI
import UIKit

/// Editable "uppercase label above bold value" row used inside a `Card`,
/// matching the prototype's form fields (About You, Workplace, Add
/// Service...). Stack several inside a `Card` with `CardRowDivider`
/// between them.
struct FormFieldRow: View {
    let label: String
    @Binding var text: String
    var placeholder: String = ""
    var keyboardType: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            EyebrowText(text: label)
            TextField(
                "",
                text: $text,
                prompt: Text(placeholder).foregroundColor(AppColor.textMuted)
            )
            .font(.system(size: 15.5, weight: .semibold))
            .foregroundColor(AppColor.ink)
            .keyboardType(keyboardType)
        }
        .padding(.vertical, 13)
    }
}

/// Tappable "label above value, with a trailing chevron" row — opens a
/// bottom sheet picker (specialization, service, date/time).
struct FormDisclosureRow: View {
    let label: String
    let value: String
    var isPlaceholder: Bool = false
    var valueColor: Color = AppColor.ink
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    EyebrowText(text: label)
                    Text(value)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(isPlaceholder ? AppColor.textMuted : valueColor)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppColor.chevron)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
