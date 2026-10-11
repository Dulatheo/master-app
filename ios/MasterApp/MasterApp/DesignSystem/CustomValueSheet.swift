import SwiftUI

/// Bottom sheet for entering a free-text "custom" value not present in a
/// picker list (custom specialization, custom service name). The "Add"
/// button stays disabled until the field is non-empty.
struct CustomValueSheet: View {
    let title: String
    let placeholder: String
    let onAdd: (String) -> Void

    @State private var value: String

    init(title: String, placeholder: String, initialValue: String = "", onAdd: @escaping (String) -> Void) {
        self.title = title
        self.placeholder = placeholder
        self.onAdd = onAdd
        _value = State(initialValue: initialValue)
    }

    var body: some View {
        BottomSheetContainer(title: title) {
            VStack(spacing: Spacing.base) {
                TextField(
                    "",
                    text: $value,
                    prompt: Text(placeholder).foregroundColor(AppColor.textMuted)
                )
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundColor(AppColor.ink)
                .padding(16)
                .background(AppColor.screenBackground)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                PrimaryButton(
                    title: Strings.Registration.add,
                    style: value.trimmingCharacters(in: .whitespaces).isEmpty ? .disabled : .brand
                ) {
                    let trimmed = value.trimmingCharacters(in: .whitespaces)
                    guard !trimmed.isEmpty else { return }
                    onAdd(trimmed)
                }
            }
        }
        .appSheetStyle(height: AppSheetHeight.customValue)
    }
}
