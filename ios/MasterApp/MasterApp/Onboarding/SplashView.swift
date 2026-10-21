import SwiftUI

/// Shows the app icon until the initial session load completes.
struct SplashView: View {
    let isLoading: Bool
    let onFinished: () -> Void

    var body: some View {
        Image("LaunchIcon")
            .resizable()
            .scaledToFit()
            .frame(width: 160, height: 160)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(OnboardingColor.canvas.ignoresSafeArea())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("backend.loading"))
            .onAppear {
                if !isLoading { onFinished() }
            }
            .onChange(of: isLoading) { loading in
                if !loading { onFinished() }
            }
    }
}

#Preview {
    SplashView(isLoading: true) {}
}
