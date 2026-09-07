import SwiftUI

/// Authorization step 2 content: 4-digit SMS code entry, pushed from
/// phone entry. Back pops the stack via `AppState.goBackAuthStep()`;
/// Confirm switches `RootView` to Registration via
/// `AppState.beginRegistration()`.
struct VerificationCodeStepView: View {
    @EnvironmentObject private var appState: AppState
    @State private var code: String = ""
    @State private var secondsRemaining = 42
    @FocusState private var isFieldFocused: Bool

    private let codeLength = 4
    private let mockPhone = "+7 (777) 123 - 45 - 67"

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(Strings.Auth.back) {
                appState.goBackAuthStep()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(AppColor.textSecondary)
            .padding(.top, Spacing.sm)

            Text(Strings.Auth.codeTitle)
                .font(AppFont.screenTitle)
                .foregroundColor(AppColor.ink)
                .padding(.top, 22)

            Text(Strings.Auth.codeSubtitle(phone: mockPhone))
                .font(AppFont.body)
                .foregroundColor(AppColor.textSecondary)
                .padding(.top, 10)

            otpBoxes
                .padding(.top, 26)

            resendControl
                .padding(.top, 16)

            Spacer(minLength: Spacing.base)

            PrimaryButton(title: Strings.Auth.confirm, style: .brand) {
                appState.beginRegistration()
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, Spacing.lg)
        .background(AppColor.screenBackground.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { isFieldFocused = true }
        .background(hiddenCodeField)
        .onReceive(timer) { _ in
            if secondsRemaining > 0 { secondsRemaining -= 1 }
        }
        .onAppear { isFieldFocused = true }
    }

    private var hiddenCodeField: some View {
        TextField("", text: $code)
            .keyboardType(.numberPad)
            .focused($isFieldFocused)
            .opacity(0.01)
            .onChange(of: code) { newValue in
                code = String(newValue.filter(\.isNumber).prefix(codeLength))
            }
    }

    private var otpBoxes: some View {
        HStack(spacing: 10) {
            ForEach(0..<codeLength, id: \.self) { index in
                otpBox(index: index)
            }
        }
    }

    private func otpBox(index: Int) -> some View {
        let characters = Array(code)
        let isFilled = index < characters.count
        let isActive = index == characters.count

        return Text(isFilled ? String(characters[index]) : "")
            .font(.system(size: 24, weight: .bold))
            .foregroundColor(AppColor.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .background(Color.white)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(isActive ? AppColor.brand : Color.clear, lineWidth: 2)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var resendControl: some View {
        Group {
            if secondsRemaining > 0 {
                Text(Strings.Auth.resendIn(seconds: secondsRemaining))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(AppColor.textMuted)
            } else {
                Button(Strings.Auth.resendNow) {
                    secondsRemaining = 42
                    code = ""
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppColor.brand)
            }
        }
    }
}

#Preview {
    VerificationCodeStepView().environmentObject(AppState())
}
