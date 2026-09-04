import SwiftUI

/// Gallery of the design-system building blocks. Shown as the app's
/// fallback screen until real screens land stage by stage — also doubles
/// as a quick visual sanity check that fonts/colors/components render
/// correctly in a freshly opened project.
struct DesignSystemPreviewView: View {
    @State private var selectedChip = 0
    @State private var showSheet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                Text("Design System Preview")
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)

                EyebrowText(text: "Buttons")
                VStack(spacing: Spacing.sm) {
                    PrimaryButton(title: "Primary", style: .brand) {}
                    PrimaryButton(title: "Primary (dark)", style: .dark) {}
                    PrimaryButton(title: "Primary (disabled)", style: .disabled) {}
                    SecondaryButton(title: "Secondary") {}
                }

                EyebrowText(text: "Card")
                Card {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Card title")
                            .font(AppFont.cardTitle)
                        Text("Body copy inside a rounded card, matching the prototype's white surfaces.")
                            .font(AppFont.bodySmall)
                            .foregroundColor(AppColor.textSecondary)
                    }
                }

                EyebrowText(text: "Progress dots")
                ProgressDots(total: 5, currentIndex: 2)

                EyebrowText(text: "Pill chips")
                HStack(spacing: Spacing.sm) {
                    ForEach(0..<3) { index in
                        PillChip(title: "Option \(index + 1)", isSelected: index == selectedChip) {
                            selectedChip = index
                        }
                    }
                }

                EyebrowText(text: "Bottom sheet")
                PrimaryButton(title: "Open sheet", style: .brand) {
                    showSheet = true
                }

                EyebrowText(text: "Tab bar")
                TabBarView(selected: .home) { _ in }
                    .background(AppColor.screenBackground)
            }
            .padding(Spacing.lg)
        }
        .background(AppColor.screenBackground)
        .sheet(isPresented: $showSheet) {
            BottomSheetContainer(title: "Sheet title", subtitle: "Optional subtitle copy") {
                VStack(spacing: Spacing.sm) {
                    SheetOptionRow(title: "Option A", isSelected: true) {}
                    SheetOptionRow(title: "Option B", isSelected: false) {}
                }
            }
            .presentationDetents([.medium])
        }
    }
}

#Preview {
    DesignSystemPreviewView()
}
