import SwiftUI
import UIKit

struct CameraPicker: UIViewControllerRepresentable {
    let onImagePicked: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(onImagePicked: onImagePicked, dismiss: dismiss)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        picker.allowsEditing = false
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let onImagePicked: (Data) -> Void
        let dismiss: DismissAction

        init(onImagePicked: @escaping (Data) -> Void, dismiss: DismissAction) {
            self.onImagePicked = onImagePicked
            self.dismiss = dismiss
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let img = info[.originalImage] as? UIImage,
               let data = img.jpegData(compressionQuality: 0.9) {
                onImagePicked(data)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}

struct MealMediaImage: View {
    @EnvironmentObject private var store: AppStore
    let localFileName: String?
    let remotePath: String?
    var contentMode: ContentMode = .fill

    @State private var local: UIImage?
    @State private var remoteURL: URL?

    var body: some View {
        Group {
            if let img = local ?? store.cachedImage(fileName: localFileName) {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if let remoteURL {
                AsyncImage(url: remoteURL) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: contentMode)
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .task(id: "\(localFileName ?? "")|\(remotePath ?? "")") {
            if let img = await store.loadImage(fileName: localFileName) {
                local = img
                return
            }
            local = nil
            if let remotePath {
                remoteURL = await store.signedURL(for: remotePath)
            }
        }
    }

    private var placeholder: some View {
        ZStack {
            KinWhyTheme.muted
            Image(systemName: "fork.knife")
                .foregroundStyle(KinWhyTheme.mutedForeground)
        }
    }
}
