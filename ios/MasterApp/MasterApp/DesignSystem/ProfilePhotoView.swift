import SwiftUI
import UIKit

extension ProfilePhoto {
    @MainActor
    init(image: UIImage) throws {
        guard image.size.width > 0, image.size.height > 0 else { throw BackendError.invalidResponse }
        let factor = min(1, 1600 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * factor, height: image.size.height * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        for quality in [0.8, 0.65, 0.5, 0.35] {
            if let data = resized.jpegData(compressionQuality: quality), data.count <= 1_048_576 {
                self.init(data: data)
                return
            }
        }
        throw BackendError.server(400, L("backend.photoInvalid"))
    }
}

/// Authenticated, in-memory image loading. No public URLs or disk cache.
struct ProfilePhotoView: View {
    @EnvironmentObject private var session: AuthSession
    let photo: ProfilePhoto
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                AppColor.placeholderStripeLighter.overlay {
                    if failed {
                        Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                            .foregroundColor(AppColor.textSecondary)
                            .accessibilityLabel(L("backend.photoLoadFailed"))
                    } else { ProgressView() }
                }
            }
        }
        .task(id: "\(photo.id)-\(attempt)") {
            image = nil
            failed = false
            do {
                let data: Data
                if let local = photo.data { data = local }
                else if let backend = session.backend { data = try await backend.photoData(photo) }
                else { throw BackendError.invalidResponse }
                try Task.checkCancellation()
                guard let decoded = UIImage(data: data) else { throw BackendError.invalidResponse }
                image = decoded
            } catch is CancellationError { }
            catch { failed = true }
        }
        .contextMenu {
            if failed { Button(L("backend.retry")) { attempt += 1 } }
        }
    }
}
