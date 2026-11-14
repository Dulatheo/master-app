import SwiftUI

/// "Help & support": WhatsApp and email with a prefilled text, the reply hours and the FAQ page.
/// The More tab shows it in its settings sheet; the sign-in and registration screens through `supportHelpButton()`.
struct SupportView: View {
    @StateObject private var model: SupportViewModel
    @Environment(\.openURL) private var openURL
    @State private var openFailed = false

    init(session: AuthSession) {
        _model = StateObject(wrappedValue: SupportViewModel.make(session))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.base) {
                Text(Strings.Support.intro)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                switch model.state {
                case .loading:
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, Spacing.xl)
                case .failed:
                    VStack(spacing: Spacing.md) {
                        Text(Strings.Support.loadFailed)
                            .font(AppFont.body).multilineTextAlignment(.center)
                        Button(L("backend.retry")) { Task { await model.load() } }
                            .accessibilityIdentifier("support-retry")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.xl)
                case .loaded(let contacts):
                    loaded(contacts)
                }
            }
            .padding(Spacing.lg)
        }
        .foregroundColor(AppColor.ink)
        .background(AppColor.screenBackground.ignoresSafeArea())
        .task { await model.load() }
        .alert(Strings.Support.openFailed, isPresented: $openFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        }
    }

    @ViewBuilder
    private func loaded(_ contacts: SupportContacts) -> some View {
        PrimaryButton(title: Strings.Support.whatsapp, style: .brand) {
            open(SupportViewModel.whatsappURL(contacts, message: SupportViewModel.message(Strings.Support.whatsappMessage, appLine: AppInfo.supportLine)))
        }
        .accessibilityIdentifier("support-whatsapp")
        Button(Strings.Support.email) {
            open(SupportViewModel.emailURL(contacts, subject: Strings.Support.emailSubject, appLine: AppInfo.supportLine))
        }
        .buttonStyle(AppButtonStyle(variant: .secondary))
        .accessibilityIdentifier("support-email")
        Card {
            VStack(spacing: 0) {
                HStack {
                    Text(Strings.Support.hoursLabel).font(AppFont.rowTitle)
                    Spacer()
                    Text(contacts.hours).font(AppFont.body).foregroundColor(AppColor.textSecondary)
                }
                .padding(.vertical, Spacing.sm)
                CardRowDivider()
                Button { open(SupportViewModel.pageURL(contacts, language: SupportViewModel.appLanguage)) } label: {
                    HStack {
                        Text(Strings.Support.faq).font(AppFont.rowTitle)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundColor(AppColor.chevron)
                    }
                    .padding(.vertical, Spacing.sm)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("support-faq")
            }
        }
    }

    private func open(_ url: URL?) {
        guard let url else { openFailed = true; return }
        openURL(url) { accepted in if !accepted { openFailed = true } }
    }
}

/// A "Help" button in the navigation bar that opens `SupportView` in a sheet.
private struct SupportHelpButton: ViewModifier {
    @EnvironmentObject private var session: AuthSession
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(Strings.Support.helpButton) { isPresented = true }
                        .accessibilityIdentifier("support-help")
                }
            }
            .sheet(isPresented: $isPresented) {
                NavigationStack {
                    SupportView(session: session)
                        .navigationTitle(Strings.More.helpAndSupport)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button(Strings.Registration.done) { isPresented = false }
                            }
                        }
                }
                .tint(AppColor.brand)
                .preferredColorScheme(.light)
            }
    }
}

extension View {
    /// Adds the "Help" button to this screen's navigation bar.
    func supportHelpButton() -> some View { modifier(SupportHelpButton()) }
}

#Preview {
    NavigationStack { SupportView(session: AuthSession()) }
}
