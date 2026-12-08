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
    var thumbnailSize: CGFloat? = nil

    @State private var local: UIImage?
    @State private var remoteURL: URL?
    @State private var isLoading = true
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let img = local ?? store.cachedImage(fileName: localFileName, maxPixelSize: thumbnailSize) {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if let remoteURL {
                AsyncImage(url: remoteURL, transaction: Transaction(animation: .easeOut(duration: 0.22))) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: contentMode)
                            .transition(.opacity)
                    case .failure:
                        emptyFallback
                    default:
                        skeletonView
                    }
                }
            } else if isLoading && (localFileName != nil || remotePath != nil) {
                skeletonView
            } else {
                emptyFallback
            }
        }
        .task(id: "\(localFileName ?? "")|\(remotePath ?? "")|\(thumbnailSize.map { Int($0.rounded()) } ?? 0)") {
            isLoading = true
            if let img = await store.loadImage(fileName: localFileName, maxPixelSize: thumbnailSize) {
                local = img
                isLoading = false
                return
            }
            local = nil
            if let remotePath {
                remoteURL = await store.signedURL(for: remotePath)
            } else {
                remoteURL = nil
            }
            isLoading = false
        }
    }

    private var skeletonView: some View {
        KinWhyTheme.muted
            .opacity(pulse ? 0.55 : 1.0)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
    }

    private var emptyFallback: some View {
        ZStack {
            KinWhyTheme.muted
            Image(systemName: "fork.knife")
                .font(.caption)
                .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
        }
    }
}
