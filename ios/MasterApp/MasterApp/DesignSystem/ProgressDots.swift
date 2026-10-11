import SwiftUI

/// Registration step indicator: the active step renders as an elongated
/// pill, the rest as small grey dots (matches the registration progress
/// indicator at the bottom of every Registration screen).
struct ProgressDots: View {
    let total: Int
    let currentIndex: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { index in
                Capsule()
                    .fill(index == currentIndex ? AppColor.brand : AppColor.dotInactive)
                    .frame(width: index == currentIndex ? 22 : 5, height: 5)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: currentIndex)
    }
}
