import SwiftUI

/// 6-digit code entry. The copy and the confirm button style come from
/// `type`; data and actions come from `source`.
struct VerificationCodeStepView<Source: CodeVerificationSource>: View {
    let type: CodeVerificationType
    @ObservedObject var source: Source
    @State private var code: String = ""
    @State private var now = Date()
    @State private var showError = false
    @FocusState private var isFieldFocused: Bool

    private let codeLength = 6
    private var secondsRemaining: Int { max(0, Int(ceil(source.resendAvailableAt.timeIntervalSince(now)))) }

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(type.subtitle(phone: source.phone))
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 22)

                otpBoxes
                    .padding(.top, 26)
                    .background(hiddenCodeField)
                    .contentShape(Rectangle())
                    .onTapGesture { isFieldFocused = true }

                resendControl
                    .padding(.top, 16)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppColor.screenBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: source.isBusy ? L("backend.wait") : type.confirmTitle,
                          style: confirmStyle) {
                isFieldFocused = false
                Task { showError = !(await source.confirm(code)) }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.base)
            .background(.bar)
        }
        .navigationTitle(type.title)
        .onReceive(timer) { _ in
            now = Date()
        }
        .onAppear { isFieldFocused = true }
        .alert(L("backend.errorTitle"), isPresented: $showError) {
            Button(Strings.Registration.done, role: .cancel) { isFieldFocused = true }
        } message: { Text(source.lastError ?? L("backend.requestFailed")) }
    }

    private var confirmStyle: PrimaryButton.Style {
        guard code.count == codeLength && !source.isBusy else { return .disabled }
        return type.isDestructive ? .destructive : .brand
    }

    private var hiddenCodeField: some View {
        TextField("", text: $code)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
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
                    Task {
                        if await source.resend() { code = ""; now = Date() }
                        else { showError = true }
                    }
                }
                .disabled(source.isBusy)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppColor.brand)
            }
        }
    }
}

#Preview {
    let deps = AppDependencies()
    return VerificationCodeStepView(type: .createAccount, source: deps.session).appEnvironment(deps)
}
