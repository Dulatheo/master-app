import SwiftUI

/// Registration step 1: basic profile info.
struct AboutYouView: View {
    @EnvironmentObject private var appState: AppState

    @State private var hasPhoto = false
    @State private var firstName = ""
    @State private var lastName = ""
    @State private var email = ""
    @State private var dateOfBirth: Date?
    @State private var showDatePicker = false

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(Strings.Registration.back) {
                    appState.go(to: .verificationCode)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppColor.textSecondary)
                .padding(.top, Spacing.sm)

                Text(Strings.Registration.aboutYouTitle)
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)
                    .padding(.top, 20)
                    .padding(.bottom, 14)

                photoCard

                Card {
                    VStack(spacing: 0) {
                        FormFieldRow(label: Strings.Registration.firstName, text: $firstName, placeholder: Strings.Registration.firstNamePlaceholder)
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.lastName, text: $lastName, placeholder: Strings.Registration.lastNamePlaceholder)
                        CardRowDivider()
                        FormDisclosureRow(
                            label: Strings.Registration.dateOfBirth,
                            value: dateOfBirth.map { Self.dateFormatter.string(from: $0) } ?? Strings.Registration.dateOfBirthPlaceholder,
                            isPlaceholder: dateOfBirth == nil
                        ) {
                            showDatePicker = true
                        }
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.email, text: $email, placeholder: Strings.Registration.emailPlaceholder, keyboardType: .emailAddress)
                    }
                }
                .padding(.top, 12)

                Spacer(minLength: Spacing.xl)

                PrimaryButton(title: Strings.Registration.next, style: .brand) {
                    appState.go(to: .myWork)
                }
                ProgressDots(total: 5, currentIndex: 0)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.base)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .sheet(isPresented: $showDatePicker) {
            dateOfBirthSheet
        }
    }

    private var photoCard: some View {
        Card(radius: Radius.cardLarge) {
            HStack(spacing: 14) {
                Group {
                    if hasPhoto {
                        Circle()
                            .fill(AppColor.brand)
                            .overlay(
                                Image(systemName: "person.fill")
                                    .foregroundColor(.white)
                                    .font(.system(size: 26))
                            )
                    } else {
                        RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                            .fill(AppColor.placeholderStripeLighter)
                            .overlay(
                                Image(systemName: "camera")
                                    .foregroundColor(AppColor.textSecondary)
                            )
                    }
                }
                .frame(width: 76, height: 76)

                VStack(alignment: .leading, spacing: 4) {
                    Text(Strings.Registration.photoTitle)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AppColor.ink)
                    Text(Strings.Registration.photoSubtitle)
                        .font(.system(size: 12))
                        .foregroundColor(AppColor.textSecondary)
                    Button(hasPhoto ? Strings.Registration.photoChange : Strings.Registration.photoUpload) {
                        hasPhoto.toggle()
                    }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(AppColor.brand)
                    .padding(.top, 4)
                }
            }
        }
    }

    private var dateOfBirthSheet: some View {
        BottomSheetContainer(title: Strings.Registration.dateOfBirth) {
            VStack(spacing: Spacing.base) {
                DatePicker(
                    "",
                    selection: Binding(get: { dateOfBirth ?? Self.defaultBirthDate }, set: { dateOfBirth = $0 }),
                    displayedComponents: .date
                )
                .datePickerStyle(.wheel)
                .labelsHidden()

                PrimaryButton(title: Strings.Registration.done, style: .brand) {
                    showDatePicker = false
                }
            }
        }
        .presentationDetents([.medium])
    }

    private static var defaultBirthDate: Date {
        Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()
    }
}

#Preview {
    AboutYouView().environmentObject(AppState())
}
