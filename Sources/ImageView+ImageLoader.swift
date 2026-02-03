#if canImport(UIKit)
import UIKit

private var imageLoaderRequestedURLKey: UInt8 = 0

extension UIImageView {
    /// Loads the image from the URL and sets it when done. If you set a new URL before the previous load finishes, the previous result is ignored. Optional placeholder, failure image, and fade transition duration.
    public func setImage(from url: URL?, placeholder: PlatformImage? = nil, onFailure: PlatformImage? = nil, transitionDuration: TimeInterval = 0, loader: ImageLoader = .defaultLoader) {
        let requestedURL = url
        if requestedURL == nil {
            image = nil
        } else if let placeholder = placeholder {
            image = placeholder
        }
        objc_setAssociatedObject(self, &imageLoaderRequestedURLKey, requestedURL, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        guard let url = requestedURL else { return }
        Task { @MainActor in
            let img = await loader.image(for: url)
            guard objc_getAssociatedObject(self, &imageLoaderRequestedURLKey) as? URL == url else { return }
            let newImage = img ?? onFailure ?? image
            if transitionDuration > 0 {
                UIView.transition(with: self, duration: transitionDuration, options: .transitionCrossDissolve) {
                    self.image = newImage
                }
            } else {
                image = newImage
            }
        }
    }

    /// Loads the image from the URL string. Nil or invalid string clears the image.
    public func setImage(from urlString: String?, placeholder: PlatformImage? = nil, onFailure: PlatformImage? = nil, transitionDuration: TimeInterval = 0, loader: ImageLoader = .defaultLoader) {
        setImage(from: urlString.flatMap(URL.init(string:)), placeholder: placeholder, onFailure: onFailure, transitionDuration: transitionDuration, loader: loader)
    }
}
#elseif canImport(AppKit)
import AppKit

private var imageLoaderRequestedURLKey: UInt8 = 0

extension NSImageView {
    /// Loads the image from the URL and sets it when done. If you set a new URL before the previous load finishes, the previous result is ignored. Optional placeholder, failure image, and fade transition duration.
    public func setImage(from url: URL?, placeholder: PlatformImage? = nil, onFailure: PlatformImage? = nil, transitionDuration: TimeInterval = 0, loader: ImageLoader = .defaultLoader) {
        let requestedURL = url
        if requestedURL == nil {
            image = nil
        } else if let placeholder = placeholder {
            image = placeholder
        }
        objc_setAssociatedObject(self, &imageLoaderRequestedURLKey, requestedURL, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        guard let url = requestedURL else { return }
        Task { @MainActor in
            let img = await loader.image(for: url)
            guard objc_getAssociatedObject(self, &imageLoaderRequestedURLKey) as? URL == url else { return }
            let newImage = img ?? onFailure ?? image
            if transitionDuration > 0 {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = transitionDuration
                    ctx.allowsImplicitAnimation = true
                    self.animator().image = newImage
                }, completionHandler: nil)
            } else {
                image = newImage
            }
        }
    }

    /// Loads the image from the URL string. Nil or invalid string clears the image.
    public func setImage(from urlString: String?, placeholder: PlatformImage? = nil, onFailure: PlatformImage? = nil, transitionDuration: TimeInterval = 0, loader: ImageLoader = .defaultLoader) {
        setImage(from: urlString.flatMap(URL.init(string:)), placeholder: placeholder, onFailure: onFailure, transitionDuration: transitionDuration, loader: loader)
    }
}
#endif
