import SwiftUI

/// Registration step 2 content: specialization, experience, portfolio.
struct MyWorkStepView: View {
    @EnvironmentObject private var appState: AppState
    @State private var activeSheet: WorkSheet?
    @State private var photoError: String?
    @State private var photoCategory = "work"

    private enum WorkSheet: Identifiable {
        case picker
        case custom
        var id: Int { hashValue }
    }

    private static let portfolioLimit = 6

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.Registration.myWorkSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 14)

                Card {
                    VStack(spacing: 0) {
                        FormDisclosureRow(
                            label: Strings.Registration.specialization,
                            value: appState.registrationDraft.specialization ?? Strings.Registration.specializationPlaceholder,
                            isPlaceholder: appState.registrationDraft.specialization == nil
                        ) {
                            activeSheet = .picker
                        }
                        CardRowDivider()
                        experienceSection
                    }
                }

                portfolioCard
                    .padding(.top, 12)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .picker:
                specializationPickerSheet
            case .custom:
                customSpecializationSheet
            }
        }
        .alert(L("backend.errorTitle"), isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(photoError ?? "") }
    }

    private var experienceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            EyebrowText(text: Strings.Registration.yearsOfExperience)
            FlowLayout(spacing: 7) {
                ForEach(Array(RegistrationMocks.experienceOptions.enumerated()), id: \.offset) { index, label in
                    PillChip(title: label, isSelected: appState.registrationDraft.experienceIndex == index) {
                        appState.registrationDraft.experienceIndex = index
                    }
                }
            }
        }
        .padding(.vertical, 14)
    }

    private var portfolioCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 11) {
                EyebrowText(text: L("bookingPage.profilePhotos"))
                Picker(L("bookingPage.photoCategory"), selection: $photoCategory) {
                    ForEach(["work", "diploma", "workplace"], id: \.self) { category in
                        Text(L("bookingPage.photo." + category)).tag(category)
                    }
                }.pickerStyle(.segmented)
                if appState.usesBackend {
                    Text(L("backend.photosSaveHint")).font(.caption).foregroundColor(AppColor.textMuted)
                }

                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(appState.registrationDraft.photos.portfolio.filter { ($0.category ?? "work") == photoCategory }) { photo in
                        ProfilePhotoView(photo: photo)
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                Button {
                                    appState.registrationDraft.photos.portfolio.removeAll { $0.id == photo.id }
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.title3).symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, .black.opacity(0.65))
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L("backend.removePhoto"))
                            }
                    }

                    if appState.registrationDraft.photos.portfolio.count < Self.portfolioLimit {
                        MediaPickerButton(selectionLimit: Self.portfolioLimit - appState.registrationDraft.photos.portfolio.count) { images in
                            do {
                                let photos = try images.prefix(Self.portfolioLimit - appState.registrationDraft.photos.portfolio.count).map { image in
                                    var photo = try ProfilePhoto(image: image)
                                    photo.category = photoCategory
                                    return photo
                                }
                                appState.registrationDraft.photos.portfolio.append(contentsOf: photos)
                            } catch { photoError = error.localizedDescription }
                        } label: {
                            RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                                .foregroundColor(AppColor.dashedBorder)
                                .frame(width: 96, height: 96)
                                .overlay(
                                    VStack(spacing: 3) {
                                        Image(systemName: "plus")
                                            .font(.system(size: 20))
                                        Text(Strings.Registration.portfolioAdd)
                                            .font(.system(size: 10.5, weight: .semibold))
                                    }
                                    .foregroundColor(AppColor.brand)
                                )
                        }
                    }
                }

                Text(L("bookingPage.photoHint"))
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textMuted)
            }
        }
    }

    private var specializationPickerSheet: some View {
        BottomSheetContainer(
            title: Strings.Registration.specializationSheetTitle,
            subtitle: Strings.Registration.specializationSheetSubtitle
        ) {
            ScrollView {
                VStack(spacing: Spacing.sm) {
                    ForEach(RegistrationMocks.specializations + appState.registrationDraft.customSpecializations, id: \.self) { option in
                        SheetOptionRow(title: option, isSelected: appState.registrationDraft.specialization == option) {
                            appState.registrationDraft.specialization = option
                            activeSheet = nil
                        }
                    }
                    Button {
                        activeSheet = .custom
                    } label: {
                        Text(Strings.Registration.addCustomOption)
                            .font(AppFont.rowTitle)
                            .foregroundColor(AppColor.brand)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                                    .foregroundColor(AppColor.dashedBorder)
                            )
                    }
                }
            }
        }
        .appSheetStyle(
            height: AppSheetHeight.optionList(
                rows: RegistrationMocks.specializations.count + appState.registrationDraft.customSpecializations.count,
                hasSubtitle: true,
                extraRows: 1
            )
        )
    }

    private var customSpecializationSheet: some View {
        CustomValueSheet(
            title: Strings.Registration.customSpecializationTitle,
            placeholder: Strings.Registration.customSpecializationPlaceholder
        ) { value in
            appState.registrationDraft.customSpecializations.append(value)
            appState.registrationDraft.specialization = value
            activeSheet = nil
        }
    }
}

#Preview {
    MyWorkStepView().environmentObject(AppState())
}
