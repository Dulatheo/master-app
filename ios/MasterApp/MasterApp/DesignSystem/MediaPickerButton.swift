import SwiftUI
import PhotosUI
import UIKit

/// Wraps any tap target (an avatar circle, a "+Add" tile) with a source
/// picker: Camera or Photo Library.
///
/// The library option uses `PhotosPicker` (PHPicker under the hood),
/// which runs out of process -- the app never touches the library
/// itself, so iOS requires no permission prompt and no Info.plist key
/// for it at all. That's deliberate, not a missing permission request.
/// The camera option does need permission (`NSCameraUsageDescription`,
/// declared in the project's build settings) -- iOS shows that system
/// prompt itself the first time `UIImagePickerController` with a camera
/// source is presented.
struct MediaPickerButton<Label: View>: View {
    /// 1 = single image, 0 = unlimited.
    private let selectionLimit: Int
    private let onPick: ([UIImage]) -> Void
    private let label: () -> Label

    @State private var showSourceDialog = false
    @State private var showCamera = false
    @State private var photoPickerItems: [PhotosPickerItem] = []
    @State private var isPhotoPickerPresented = false

    init(
        selectionLimit: Int = 1,
        onPick: @escaping ([UIImage]) -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.selectionLimit = selectionLimit
        self.onPick = onPick
        self.label = label
    }

    private var isCameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    var body: some View {
        Button {
            showSourceDialog = true
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .confirmationDialog(Strings.Media.chooseSource, isPresented: $showSourceDialog, titleVisibility: .visible) {
            if isCameraAvailable {
                Button(Strings.Media.takePhoto) {
                    showCamera = true
                }
            }
            Button(Strings.Media.chooseFromLibrary) {
                isPhotoPickerPresented = true
            }
            Button(Strings.Media.cancel, role: .cancel) {}
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraCaptureView(
                onCapture: { image in
                    showCamera = false
                    onPick([image])
                },
                onCancel: {
                    showCamera = false
                }
            )
            .ignoresSafeArea()
        }
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $photoPickerItems,
            maxSelectionCount: selectionLimit == 0 ? nil : selectionLimit,
            matching: .images
        )
        .onChange(of: photoPickerItems) { newItems in
            loadPickedPhotos(newItems)
        }
    }

    private func loadPickedPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        Task {
            var images: [UIImage] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    images.append(image)
                }
            }
            await MainActor.run {
                if !images.isEmpty {
                    onPick(images)
                }
                photoPickerItems = []
            }
        }
    }
}

/// Bridges `UIImagePickerController`'s camera source into SwiftUI.
/// SwiftUI has no native camera-capture view; this is the standard
/// UIKit-representable wrapper for it.
private struct CameraCaptureView: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, onCancel: onCancel)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onCapture: (UIImage) -> Void
        let onCancel: () -> Void

        init(onCapture: @escaping (UIImage) -> Void, onCancel: @escaping () -> Void) {
            self.onCapture = onCapture
            self.onCancel = onCancel
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            } else {
                onCancel()
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel()
        }
    }
}
