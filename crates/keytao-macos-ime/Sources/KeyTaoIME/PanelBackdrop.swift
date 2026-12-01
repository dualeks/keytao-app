import Cocoa
import ImageIO

final class PanelBackdrop {
    private let layer = CALayer()
    private static let cache = ImageCache()
    private weak var host: NSView?
    private weak var content: NSView?
    private var materialView: NSView?
    private var desktopBackdrop: NSVisualEffectView?
    private var currentMaterial: CandidatePanelMaterial = .flat
    private let tintView = NSView()
    private var maskRadius: CGFloat?

    var usesNativeGlass: Bool { desktopBackdrop != nil }

    func attach(to view: NSView, content: NSView, imageGravity: CALayerContentsGravity = .resizeAspectFill) {
        host = view
        self.content = content
        content.frame = view.bounds
        content.autoresizingMask = [.width, .height]
        content.wantsLayer = true
        view.addSubview(content)
        layer.contentsGravity = imageGravity
        layer.masksToBounds = true
        layer.actions = ["contents": NSNull(), "opacity": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer.frame = content.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        content.layer?.insertSublayer(layer, at: 0)
    }

    func apply(_ id: String?, fill: ThemeColor, material: CandidatePanelMaterial?, radius: CGFloat,
               scheme: EffectiveThemeColorScheme) {
        let image = Self.cache.image(for: id)
        layer.contents = image
        layer.opacity = Float(fill.alpha) / 255
        let requested = material ?? .flat
        if requested != currentMaterial, let host, let content {
            currentMaterial = requested
            #if compiler(>=6.2)
            if #available(macOS 26.0, *), let glass = materialView as? NSGlassEffectView {
                glass.contentView = nil
            }
            #endif
            content.removeFromSuperview()
            content.translatesAutoresizingMaskIntoConstraints = true
            tintView.removeFromSuperview()
            desktopBackdrop?.removeFromSuperview()
            desktopBackdrop = nil
            layer.removeFromSuperlayer()
            layer.frame = content.bounds
            content.layer?.insertSublayer(layer, at: 0)
            materialView?.removeFromSuperview()
            materialView = requested == .flat ? nil : makeMaterialView(requested)
            maskRadius = nil
            if let materialView {
                materialView.frame = host.bounds
                materialView.autoresizingMask = [.width, .height]
                host.addSubview(materialView)
                content.frame = materialView.bounds
                #if compiler(>=6.2)
                if #available(macOS 26.0, *), let glass = materialView as? NSGlassEffectView {
                    // Give the glass a backdrop from the desktop behind the non-activating panel.
                    let desktop = NSVisualEffectView(frame: host.bounds)
                    desktop.autoresizingMask = [.width, .height]
                    desktop.blendingMode = .behindWindow
                    desktop.material = .menu
                    desktop.state = .active
                    desktop.wantsLayer = true
                    host.addSubview(desktop, positioned: .below, relativeTo: glass)
                    layer.removeFromSuperlayer()
                    layer.frame = desktop.bounds
                    desktop.layer?.addSublayer(layer)
                    desktopBackdrop = desktop
                    glass.contentView = content
                } else {
                    materialView.addSubview(content)
                }
                #else
                materialView.addSubview(content)
                #endif
            } else {
                content.frame = host.bounds
                host.addSubview(content)
            }
        }
        host?.layer?.backgroundColor = image == nil && materialView == nil ? fill.cgColor : nil
        if let materialView {
            let appearance: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
            if materialView.appearance?.name != appearance {
                materialView.appearance = NSAppearance(named: appearance)
            }
            if desktopBackdrop?.appearance?.name != appearance {
                desktopBackdrop?.appearance = materialView.appearance
            }
        }
        if let frost = materialView as? NSVisualEffectView {
            tintView.layer?.backgroundColor = fill.nsColor.withAlphaComponent(CGFloat(fill.alpha) / 255 * 0.28).cgColor
            if radius != maskRadius {
                maskRadius = radius
                frost.maskImage = Self.roundedMask(radius)
            }
        }
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = materialView as? NSGlassEffectView {
            if glass.cornerRadius != radius { glass.cornerRadius = radius }
            if radius != maskRadius {
                maskRadius = radius
                desktopBackdrop?.maskImage = Self.roundedMask(radius)
            }
            let tint = fill.nsColor.withAlphaComponent(CGFloat(fill.alpha) / 255 * 0.16)
            if glass.tintColor != tint { glass.tintColor = tint }
        }
        #endif
    }

    private func makeMaterialView(_ material: CandidatePanelMaterial) -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), material == .liquid {
            let glass = NSGlassEffectView()
            glass.style = .clear
            return glass
        }
        #endif
        let frost = NSVisualEffectView()
        frost.blendingMode = .behindWindow
        frost.material = .popover
        frost.state = .active
        tintView.wantsLayer = true
        tintView.frame = frost.bounds
        tintView.autoresizingMask = [.width, .height]
        frost.addSubview(tintView)
        return frost
    }

    private static func roundedMask(_ radius: CGFloat) -> NSImage? {
        guard radius > 0 else { return nil }
        let inset = ceil(radius)
        let size = NSSize(width: inset * 2 + 1, height: inset * 2 + 1)
        let mask = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
        return mask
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
