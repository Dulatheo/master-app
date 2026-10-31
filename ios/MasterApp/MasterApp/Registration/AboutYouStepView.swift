import SwiftUI

/// Registration step 1 content: basic profile info. Back/Next chrome and
/// progress dots live once in `RegistrationView`, not here. Fields read
/// and write straight into `AppState.registrationDraft` so nothing is
/// lost if this view is torn down and rebuilt while paging.
struct AboutYouStepView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var session: AuthSession
    @State private var showBirthDateSheet = false
    @State private var photoError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                photoCard

                Card {
                    VStack(spacing: 0) {
                        FormFieldRow(label: Strings.Registration.firstName, text: $appState.registrationDraft.firstName, placeholder: Strings.Registration.firstNamePlaceholder)
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.lastName, text: $appState.registrationDraft.lastName, placeholder: Strings.Registration.lastNamePlaceholder)
                        CardRowDivider()
                        FormDisclosureRow(
                            label: Strings.Registration.dateOfBirth,
                            value: Self.birthDateFormatter.string(from: displayedBirthDate),
                            valueColor: AppColor.brand
                        ) {
                            showBirthDateSheet = true
                        }
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.email, text: $appState.registrationDraft.email, placeholder: Strings.Registration.emailPlaceholder, keyboardType: .emailAddress)
                    }
                }
                .padding(.top, 12)

                if !appState.masterPhone.isEmpty { phoneCard.padding(.top, 12) }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showBirthDateSheet) {
            birthDateSheet
        }
        .alert(L("backend.errorTitle"), isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(photoError ?? "") }
    }

    private var displayedBirthDate: Date {
        appState.registrationDraft.dateOfBirth ?? Self.defaultBirthDate
    }

    private var photoCard: some View {
        Card(radius: Radius.cardLarge) {
            HStack(spacing: 14) {
                MediaPickerButton(selectionLimit: 1) { images in
                    if let image = images.first {
                        do { appState.registrationDraft.photos.avatar = try ProfilePhoto(image: image) }
                        catch { photoError = error.localizedDescription }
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
                    if session.usesBackend {
                        Text(L("backend.photosSaveHint")).font(.caption).foregroundColor(AppColor.textMuted)
                    }
                    Text(appState.registrationDraft.photos.avatar != nil ? Strings.Registration.photoChange : Strings.Registration.photoUpload)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(AppColor.brand)
                        .padding(.top, 4)
                    if appState.registrationDraft.photos.avatar != nil {
                        Button(L("backend.removePhoto"), role: .destructive) { appState.registrationDraft.photos.avatar = nil }
                            .font(.caption)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var avatarThumbnail: some View {
        Group {
            if let photo = appState.registrationDraft.photos.avatar {
                ProfilePhotoView(photo: photo)
            } else {
                AppColor.placeholderStripeLighter
                    .overlay(
                        Image(systemName: "camera")
                            .foregroundColor(AppColor.textSecondary)
                    )
            }
        }
        .frame(width: 76, height: 76)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
    }

    private var birthDateSheet: some View {
        BirthDateSheet(date: displayedBirthDate) { date in
            appState.registrationDraft.dateOfBirth = date
        }
    }

    private static var defaultBirthDate: Date {
        BookingCalendar.calendar.date(byAdding: .year, value: -25, to: Date()) ?? Date()
    }

    private static let birthDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    /// Sign-in number: read-only for now (changing it will come later).
    private var phoneCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Card {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 5) {
                        EyebrowText(text: L("profile.phone"))
                        Text(ContactPhoneFormat.format(appState.masterPhone))
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundColor(AppColor.ink)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "lock.fill")
                        .font(.system(size: 13))
                        .foregroundColor(AppColor.textMuted)
                }
                .padding(.vertical, 13)
                .accessibilityElement(children: .combine)
            }
            Text(L("profile.phoneHint"))
                .font(.system(size: 12))
                .foregroundColor(AppColor.textMuted)
                .padding(.horizontal, 4)
        }
    }
}

private struct BirthDateSheet: View {
    let onSave: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var date: Date

    init(date: Date, onSave: @escaping (Date) -> Void) {
        self.onSave = onSave
        _date = State(initialValue: date)
    }

    var body: some View {
        BottomSheetContainer(title: Strings.Registration.dateOfBirth) {
            VStack(spacing: Spacing.base) {
                DatePicker("", selection: $date, in: ...Date(), displayedComponents: .date)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .tint(AppColor.brand)
                    .frame(maxWidth: .infinity)
                    .frame(height: AppSheetHeight.timeWheel)

                PrimaryButton(title: Strings.Registration.done, style: .brand) {
                    onSave(date)
                    dismiss()
                }
            }
        }
        .preferredColorScheme(.light)
        .appSheetStyle(height: AppSheetHeight.dateWheel)
    }
}

#Preview {
    AboutYouStepView().appEnvironment(AppState())
}
