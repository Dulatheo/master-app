import SwiftUI

/// Shared photo editor displayed with the workplace, in registration and settings.
struct ProfilePortfolioView: View {
    @EnvironmentObject private var appState: AppState
    @State private var photoError: String?
    @State private var photoCategory = "work"
    private static let portfolioLimit = 6

    var body: some View {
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
        .alert(L("backend.errorTitle"), isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(photoError ?? "") }
    }
}
