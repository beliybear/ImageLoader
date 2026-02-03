import Foundation
#if canImport(UIKit)
import UIKit
public typealias PlatformImage = UIImage
#elseif canImport(AppKit)
import AppKit
public typealias PlatformImage = NSImage
#endif

/// Disk cache image format: PNG (lossless) or JPEG (smaller for photos).
public enum ImageLoaderDiskFormat {
    case png
    case jpeg(quality: CGFloat = 0.85)
}

/// Loads and caches images by URL. Memory + optional disk cache; coalescing for same URL.
public final class ImageLoader {
    public static let defaultLoader = ImageLoader()

    private let session: URLSession
    private let memoryCache: NSCache<NSURL, PlatformImage>
    private let diskCacheURL: URL?
    private let fileManager: FileManager
    private let diskFormat: ImageLoaderDiskFormat
    private let diskCacheMaxBytes: Int?
    private let diskCacheMaxAge: TimeInterval?
    private let inFlight = InFlightImageCoalescer()
    private let diskEvictionLock = NSLock()

    /// Creates a loader with the given cache limits and optional disk cache. Pass `diskCacheDirectory: nil` to disable disk cache. `diskFormat`: .png or .jpeg(quality:) for smaller photos. Set `diskCacheMaxBytes` and/or `diskCacheMaxAge` for automatic disk eviction.
    public init(
        memoryCacheCountLimit: Int = 100,
        memoryCacheTotalCostLimit: Int = 50 * 1024 * 1024, // 50 MB
        diskCacheDirectory: String? = "ImageLoader",
        diskFormat: ImageLoaderDiskFormat = .jpeg(quality: 0.85),
        diskCacheMaxBytes: Int? = 100 * 1024 * 1024, // 100 MB default cap
        diskCacheMaxAge: TimeInterval? = 7 * 24 * 3600, // 7 days
        fileManager: FileManager = .default
    ) {
        self.session = URLSession.shared
        self.fileManager = fileManager
        self.diskFormat = diskFormat
        self.diskCacheMaxBytes = diskCacheMaxBytes
        self.diskCacheMaxAge = diskCacheMaxAge
        let cache = NSCache<NSURL, PlatformImage>()
        cache.countLimit = memoryCacheCountLimit
        cache.totalCostLimit = memoryCacheTotalCostLimit
        self.memoryCache = cache

        if let dir = diskCacheDirectory,
           let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first {
            self.diskCacheURL = caches.appendingPathComponent(dir, isDirectory: true)
            try? fileManager.createDirectory(at: diskCacheURL!, withIntermediateDirectories: true)
        } else {
            self.diskCacheURL = nil
        }
    }

    /// Loads the image for the given URL. Same URL requested by multiple callers shares one network request. Decoding runs on a background queue. Checks memory cache, then disk (if enabled), then network.
    public func image(for url: URL) async -> PlatformImage? {
        await image(for: url, maxSize: nil)
    }

    /// Loads the image for the given URL, optionally downsampling to fit within `maxSize` (keeps aspect ratio). Use for list thumbnails to reduce memory.
    public func image(for url: URL, maxSize: CGSize?) async -> PlatformImage? {
        let nsURL = url as NSURL
        if let cached = memoryCache.object(forKey: nsURL) {
            if let max = maxSize, (cached.size.width > max.width || cached.size.height > max.height) {
                return await Task.detached(priority: .userInitiated) {
                    Self.downsample(cached, maxSize: max)
                }.value
            }
            return cached
        }
        if let disk = diskCacheURL {
            let img: PlatformImage? = await Task.detached(priority: .userInitiated) { [weak self] in
                guard let self = self else { return nil as PlatformImage? }
                return self.loadFromDisk(url: url, baseURL: disk)
            }.value
            if let img = img {
                memoryCache.setObject(img, forKey: nsURL, cost: imageCost(img))
                if let max = maxSize, (img.size.width > max.width || img.size.height > max.height) {
                    return await Task.detached(priority: .userInitiated) {
                        Self.downsample(img, maxSize: max)
                    }.value
                }
                return img
            }
        }
        return await inFlight.coalesce(url: url) { [weak self] in
            guard let self = self else { return nil }
            guard let (data, _) = try? await self.session.data(from: url) else { return nil }
            let image = await Task.detached(priority: .userInitiated) {
                PlatformImage(data: data)
            }.value
            guard let image = image else { return nil }
            self.memoryCache.setObject(image, forKey: nsURL, cost: self.imageCost(image))
            if let disk = self.diskCacheURL {
                Task.detached(priority: .utility) { [weak self] in
                    self?.saveToDisk(image: image, url: url, baseURL: disk)
                }
            }
            if let max = maxSize, (image.size.width > max.width || image.size.height > max.height) {
                return await Task.detached(priority: .userInitiated) {
                    Self.downsample(image, maxSize: max)
                }.value
            }
            return image
        }
    }

    /// Loads the image from a URL string. Returns nil if the string is not a valid URL or load fails.
    public func image(from urlString: String) async -> PlatformImage? {
        guard let url = URL(string: urlString) else { return nil }
        return await image(for: url)
    }

    /// Prefetches images for the given URLs into cache (memory and disk). Skips prefetch when Low Data Mode is enabled. Call before showing a list so images appear from cache.
    public func prefetch(urls: [URL]) {
        #if canImport(UIKit)
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return }
        #endif
        for url in urls {
            Task.detached(priority: .utility) { [weak self] in
                _ = await self?.image(for: url)
            }
        }
    }

    /// Prefetches images for the given URL strings. Invalid URLs are skipped. Skips prefetch when Low Data Mode is enabled.
    public func prefetch(urlStrings: [String]) {
        prefetch(urls: urlStrings.compactMap { URL(string: $0) })
    }

    private static func downsample(_ image: PlatformImage, maxSize: CGSize) -> PlatformImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = min(maxSize.width / size.width, maxSize.height / size.height, 1)
        if scale >= 1 { return image }
        let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
        #if canImport(UIKit)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        #elseif canImport(AppKit)
        let out = NSImage(size: targetSize)
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: CGRect(origin: .zero, size: targetSize), from: CGRect(origin: .zero, size: image.size), operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
        #endif
    }

    /// Removes all images from the in-memory cache.
    public func clearMemoryCache() {
        memoryCache.removeAllObjects()
    }

    /// Removes all images from the disk cache (if enabled).
    public func clearDiskCache() {
        guard let url = diskCacheURL else { return }
        try? fileManager.removeItem(at: url)
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    }

    // MARK: - Static API (no singleton reference needed)

    /// Loads the image for the given URL using the default loader.
    public static func image(for url: URL) async -> PlatformImage? {
        await defaultLoader.image(for: url)
    }

    /// Loads the image for the given URL with optional downsampling using the default loader.
    public static func image(for url: URL, maxSize: CGSize?) async -> PlatformImage? {
        await defaultLoader.image(for: url, maxSize: maxSize)
    }

    /// Loads the image from a URL string using the default loader. Returns nil if the string is not a valid URL or load fails.
    public static func image(from urlString: String) async -> PlatformImage? {
        await defaultLoader.image(from: urlString)
    }

    /// Prefetches URLs into the default loader's cache. Skips when Low Data Mode is enabled.
    public static func prefetch(urls: [URL]) {
        defaultLoader.prefetch(urls: urls)
    }

    /// Prefetches URL strings into the default loader's cache.
    public static func prefetch(urlStrings: [String]) {
        defaultLoader.prefetch(urlStrings: urlStrings)
    }

    /// Clears the default loader's memory cache.
    public static func clearMemoryCache() {
        defaultLoader.clearMemoryCache()
    }

    /// Clears the default loader's disk cache.
    public static func clearDiskCache() {
        defaultLoader.clearDiskCache()
    }

    private func cacheFileName(for url: URL) -> String {
        let base = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? url.absoluteString
        let ext: String
        switch diskFormat {
        case .png: ext = "png"
        case .jpeg: ext = "jpg"
        }
        return "\(base).\(ext)"
    }

    private func diskFileURL(for url: URL, baseURL: URL) -> URL {
        baseURL.appendingPathComponent(cacheFileName(for: url), isDirectory: false)
    }

    private func loadFromDisk(url: URL, baseURL: URL) -> PlatformImage? {
        let path = diskFileURL(for: url, baseURL: baseURL).path
        guard let data = fileManager.contents(atPath: path), let img = PlatformImage(data: data) else {
            return nil
        }
        return img
    }

    private func saveToDisk(image: PlatformImage, url: URL, baseURL: URL) {
        let data: Data?
        switch diskFormat {
        case .png:
            #if canImport(UIKit)
            data = image.pngData()
            #elseif canImport(AppKit)
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
            data = rep.representation(using: .png, properties: [:])
            #endif
        case .jpeg(let q):
            #if canImport(UIKit)
            data = image.jpegData(compressionQuality: q)
            #elseif canImport(AppKit)
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
            data = rep.representation(using: .jpeg, properties: [.compressionFactor: q])
            #endif
        }
        guard let data = data else { return }
        diskEvictionLock.lock()
        let fileURL = diskFileURL(for: url, baseURL: baseURL)
        try? data.write(to: fileURL)
        evictDiskCacheIfNeeded(baseURL: baseURL)
        diskEvictionLock.unlock()
    }

    private func evictDiskCacheIfNeeded(baseURL: URL) {
        guard diskCacheMaxBytes != nil || diskCacheMaxAge != nil else { return }
        guard let contents = try? fileManager.contentsOfDirectory(at: baseURL, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey], options: .skipsHiddenFiles) else { return }
        var items: [(url: URL, size: Int, date: Date)] = []
        var total: Int = 0
        for url in contents {
            guard let attrs = try? fileManager.attributesOfItem(atPath: url.path),
                  let size = attrs[.size] as? Int,
                  let date = attrs[.modificationDate] as? Date else { continue }
            items.append((url, size, date))
            total += size
        }
        let now = Date()
        let maxAge = diskCacheMaxAge ?? .infinity
        let maxBytes = diskCacheMaxBytes ?? .max
        if total <= maxBytes && items.allSatisfy({ now.timeIntervalSince($0.date) <= maxAge }) { return }
        items.sort { $0.date < $1.date }
        for item in items {
            if total <= maxBytes && now.timeIntervalSince(item.date) <= maxAge { break }
            try? fileManager.removeItem(at: item.url)
            total -= item.size
        }
    }

    private func imageCost(_ image: PlatformImage) -> Int {
        #if canImport(UIKit)
        return Int(image.size.width * image.size.height * 4)
        #else
        return Int(image.size.width * image.size.height * 4)
        #endif
    }
}

private actor InFlightImageCoalescer {
    private var tasks: [URL: Task<PlatformImage?, Never>] = [:]

    func coalesce(url: URL, operation: @escaping @Sendable () async -> PlatformImage?) async -> PlatformImage? {
        if let existing = tasks[url] {
            return await existing.value
        }
        let task = Task { await operation() }
        tasks[url] = task
        defer { tasks[url] = nil }
        return await task.value
    }
}
