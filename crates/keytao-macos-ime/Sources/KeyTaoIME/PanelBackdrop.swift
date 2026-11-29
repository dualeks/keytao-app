import Cocoa
import ImageIO

final class PanelBackdrop {
    private let layer = CALayer()
    private static let cache = ImageCache()

    func attach(to view: NSView) {
        layer.contentsGravity = .resizeAspectFill
        layer.masksToBounds = true
        layer.actions = ["contents": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.insertSublayer(layer, at: 0)
    }

    func apply(_ id: String?, fill: ThemeColor) {
        let image = Self.cache.image(for: id)
        layer.contents = image
        layer.opacity = Float(fill.alpha) / 255
        layer.superlayer?.backgroundColor = image == nil ? fill.cgColor : nil
    }

    // Both floating panels are drawn on the main thread and can reuse the decoded image.
    private final class ImageCache {
        private var cachedID: String?
        private var stamp: Date?
        private var bytes: Int?
        private var nextCheck: TimeInterval = 0
        private var cachedImage: CGImage?

        func image(for id: String?) -> CGImage? {
            guard let id else {
                cachedID = nil
                cachedImage = nil
                return nil
            }
            let now = ProcessInfo.processInfo.systemUptime
            let changed = cachedID != id
            guard changed || now >= nextCheck else { return cachedImage }
            nextCheck = now + 2
            cachedID = id
            let hex = id.utf8.dropFirst(7)
            let validCustom = id.hasPrefix("custom-") && hex.count == 64 && hex.allSatisfy {
                (48...57).contains($0) || (97...102).contains($0)
            }
            guard validCustom || ["ink-mist", "tidal-blue", "dune-light"].contains(id) else {
                cachedImage = nil
                return nil
            }
            let url = ImeThemeManager.shared.backgroundsDirectory.appendingPathComponent("\(id).png")
            let info = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard changed || stamp != info?.contentModificationDate || bytes != info?.fileSize else { return cachedImage }
            stamp = info?.contentModificationDate
            bytes = info?.fileSize
            cachedImage = nil
            guard info?.isRegularFile == true, info?.isSymbolicLink != true,
                  let size = info?.fileSize, size > 0, size <= 16 * 1024 * 1024,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  CGImageSourceGetType(source) as String? == "public.png",
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  (1...1600).contains(width), (1...1600).contains(height) else { return nil }
            cachedImage = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            return cachedImage
        }
    }
}
