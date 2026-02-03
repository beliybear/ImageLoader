#if canImport(SwiftUI)
import SwiftUI

/// SwiftUI view that loads an image from a URL via ImageLoader.
@available(iOS 15.0, macOS 12.0, *)
public struct AsyncImageView: View {
    let url: URL?
    let placeholder: PlatformImage?
    let failure: PlatformImage?
    let loader: ImageLoader
    let transition: Animation?

    @State private var loadedImage: PlatformImage?
    @State private var currentURL: URL?

    public init(
        url: URL?,
        placeholder: PlatformImage? = nil,
        failure: PlatformImage? = nil,
        transition: Animation? = nil,
        loader: ImageLoader = .defaultLoader
    ) {
        self.url = url
        self.placeholder = placeholder
        self.failure = failure
        self.transition = transition
        self.loader = loader
    }

    public var body: some View {
        imageView
            .animation(transition, value: loadedImage != nil)
            .task(id: url) {
                currentURL = url
                guard let url = url else {
                    loadedImage = nil
                    return
                }
                let img = await loader.image(for: url)
                guard currentURL == url else { return }
                loadedImage = img
            }
    }

    @ViewBuilder
    private var imageView: some View {
        if let img = loadedImage {
            platformImage(img)
        } else if let placeholder = placeholder {
            platformImage(placeholder)
        } else if let failure = failure, url != nil {
            platformImage(failure)
        } else {
            Color.clear
        }
    }

    private func platformImage(_ image: PlatformImage) -> some View {
        #if canImport(UIKit)
        Image(uiImage: image)
            .resizable()
        #elseif canImport(AppKit)
        Image(nsImage: image)
            .resizable()
        #endif
    }
}
#endif
