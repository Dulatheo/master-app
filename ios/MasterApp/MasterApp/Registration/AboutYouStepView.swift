import SwiftUI

/// Registration step 1 content: basic profile info. Back/Next chrome and
/// progress dots live once in `RegistrationView`, not here. Fields read
/// and write straight into `AppState.registrationDraft` so nothing is
/// lost if this view is torn down and rebuilt while paging.
struct AboutYouStepView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.Registration.aboutYouTitle)
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)
                    .padding(.bottom, 14)

                photoCard

                Card {
                    VStack(spacing: 0) {
                        FormFieldRow(label: Strings.Registration.firstName, text: $appState.registrationDraft.firstName, placeholder: Strings.Registration.firstNamePlaceholder)
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.lastName, text: $appState.registrationDraft.lastName, placeholder: Strings.Registration.lastNamePlaceholder)
                        CardRowDivider()
                        dateOfBirthRow
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.email, text: $appState.registrationDraft.email, placeholder: Strings.Registration.emailPlaceholder, keyboardType: .emailAddress)
                    }
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
    }

    private var photoCard: some View {
        Card(radius: Radius.cardLarge) {
            HStack(spacing: 14) {
                MediaPickerButton(selectionLimit: 1) { images in
                    if let image = images.first {
                        appState.registrationDraft.avatarImage = image
                        appState.registrationDraft.hasPhoto = true
                    }
                } label: {
                    avatarThumbnail
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(Strings.Registration.photoTitle)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AppColor.ink)
                    Text(Strings.Registration.photoSubtitle)
                        .font(.system(size: 12))
                        .foregroundColor(AppColor.textSecondary)
                    Text(appState.registrationDraft.hasPhoto ? Strings.Registration.photoChange : Strings.Registration.photoUpload)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(AppColor.brand)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var avatarThumbnail: some View {
        Group {
            if let image = appState.registrationDraft.avatarImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .clipShape(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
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
    }

    private var dateOfBirthRow: some View {
        HStack {
            EyebrowText(text: Strings.Registration.dateOfBirth)
            Spacer()
            DatePicker(
                "",
                selection: Binding(
                    get: { appState.registrationDraft.dateOfBirth ?? Self.defaultBirthDate },
                    set: { appState.registrationDraft.dateOfBirth = $0 }
                ),
                displayedComponents: .date
            )
            .datePickerStyle(.compact)
            .labelsHidden()
            .tint(AppColor.brand)
        }
        .padding(.vertical, 8)
    }

    private static var defaultBirthDate: Date {
        Calendar.current.date(byAdding: .year, value: -25, to: Date()) ?? Date()
    }
}

#Preview {
    AboutYouStepView().environmentObject(AppState())
}
