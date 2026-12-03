import UIKit

final class KeyTaoIOSPressFxLayer {
    private let fxHost = CALayer()
    private var bursts = KeyTaoIOSOverlayBursts()
    private var slots = KeyTaoIOSOverlayLayerSlots()
    private var layers: [CALayer] = []
    private var motionObserver: NSObjectProtocol?

    private static let frameRate = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    private static let linear = CAMediaTimingFunction(name: .linear)
    private static let easeOut = CAMediaTimingFunction(controlPoints: 1.0 / 3, 1, 2.0 / 3, 1)
    private static let fall = CAMediaTimingFunction(controlPoints: 1.0 / 3, 0, 2.0 / 3, 1.0 / 3)
    private static let confetti: [CGColor] = [0xff6fa5, 0x3ccfa8, 0xffc93c, 0x6c8cff, 0xb98cff].map { rgb in
        UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1).cgColor
    }
    private static let star: CGPath = {
        let path = CGMutablePath()
        path.addLines(between: [CGPoint(x: 0, y: -0.5), CGPoint(x: 0.12, y: -0.12), CGPoint(x: 0.5, y: 0),
                                CGPoint(x: 0.12, y: 0.12), CGPoint(x: 0, y: 0.5), CGPoint(x: -0.12, y: 0.12),
                                CGPoint(x: -0.5, y: 0), CGPoint(x: -0.12, y: -0.12)])
        path.closeSubpath()
        return path
    }()

    init(parent: CALayer) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fxHost.frame = parent.bounds
        fxHost.masksToBounds = true
        parent.insertSublayer(fxHost, at: 0)
        CATransaction.commit()
        motionObserver = NotificationCenter.default.addObserver(
            forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            if UIAccessibility.isReduceMotionEnabled { self?.clear() }
        }
    }

    deinit {
        if let motionObserver { NotificationCenter.default.removeObserver(motionObserver) }
        fxHost.removeFromSuperlayer()
    }

    func clear() {
        bursts.clear()
        slots = KeyTaoIOSOverlayLayerSlots()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in layers {
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
        }
        layers.removeAll()
        CATransaction.commit()
    }

    func spawn(
        _ fx: KeyTaoIOSPressFx, rect: CGRect, origin: CGPoint, radius: CGFloat = 0, seed: Int = 0,
        glyph: String? = nil, font: UIFont? = nil, target: CGPoint? = nil, contentsScale: CGFloat = 1
    ) {
        guard !UIAccessibility.isReduceMotionEnabled, let rgba = fx.color else { return }
        let color = UIColor(red: rgba.red, green: rgba.green, blue: rgba.blue, alpha: rgba.alpha).cgColor
        let now = CACurrentMediaTime()
        guard let insertion = bursts.insert(fx, now: now) else { return }
        let burst = insertion.burst
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let duration = burst.duration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let evicted = insertion.evicted {
            slots.release(burstID: evicted.id) { index in layers[index].removeAllAnimations() }
        }

        func layer(_ kind: KeyTaoIOSOverlayLayerSlots.Kind, index: Int = 0,
                   expiry: TimeInterval = 0) -> CALayer? {
            acquire(kind, burst: burst, index: index, expiry: expiry == 0 ? burst.expiry : expiry, now: now)
        }
        func jitter(_ i: Int) -> CGFloat {
            KeyTaoIOSPressFx.jitter[(i + seed) % KeyTaoIOSPressFx.jitter.count]
        }
        func fade(_ alpha: CGFloat = 1) -> CABasicAnimation { Self.basic("opacity", alpha, 0) }
        switch burst.overlay {
        case .none:
            break
        case .ring:
            guard let layer = layer(.plain) else { return }
            let corner = min(radius, min(rect.width, rect.height) / 2)
            Self.ring(layer, center: center, size: rect.size, endSize: CGSize(width: 1.7 * rect.width, height: 1.7 * rect.height),
                      corner: corner, endCorner: 1.7 * corner, color: color, stroke: 2, alpha: 0.9, at: now, duration: duration)
        case .sparkle, .confetti:
            let confetti = burst.overlay == .confetti
            for i in 0..<burst.primitiveCount {
                guard let layer = layer(.plain, index: i) else { break }
                let j = jitter(i)
                let angle = CGFloat(i) * .pi / (confetti ? 6 : 4) + 0.5 * j
                let distance = 30 + 22 * j
                let end = CGPoint(x: origin.x + cos(angle) * distance, y: origin.y + sin(angle) * distance)
                layer.bounds.size = confetti ? CGSize(width: 5, height: 9) : CGSize(width: 6, height: 6)
                layer.cornerRadius = confetti ? 0 : 3
                layer.backgroundColor = confetti ? Self.confetti[i % Self.confetti.count] : color
                let rotation = j * 2 * .pi
                let motion: [CAAnimation]
                if confetti {
                    layer.position = CGPoint(x: end.x, y: end.y + 18)
                    layer.transform = CATransform3DMakeRotation(rotation, 0, 0, 1)
                    let fall = Self.basic("position", NSValue(cgPoint: CGPoint(x: 0, y: -18)),
                                          NSValue(cgPoint: .zero), timing: Self.fall)
                    fall.isAdditive = true
                    let start = CGPoint(x: origin.x, y: origin.y + 18)
                    motion = [Self.move(from: start, to: layer.position, timing: Self.easeOut), fall,
                              Self.basic("transform.rotation.z", 0, rotation)]
                } else {
                    layer.position = end
                    layer.transform = CATransform3DMakeScale(0.5, 0.5, 1)
                    motion = [Self.move(from: origin, to: end, timing: Self.easeOut), Self.basic("transform.scale", 1, 0.5)]
                }
                Self.run(layer, motion + [fade()], at: now, duration: duration)
            }
        case .stars:
            let starLife = duration - 0.16
            for i in 0..<burst.primitiveCount {
                let start = now + 0.040 * Double(i)
                guard let layer = layer(.shape, index: i, expiry: start + starLife) as? CAShapeLayer else { break }
                let j = jitter(i)
                let size = 10 + 8 * j
                layer.bounds = CGRect(x: -0.5, y: -0.5, width: 1, height: 1)
                layer.path = Self.star
                layer.fillColor = color
                layer.position = CGPoint(x: center.x + (j - 0.5) * 1.8 * rect.width,
                                         y: center.y + (jitter(2 * i + 8) - 0.5) * 1.6 * rect.height)
                layer.transform = CATransform3DScale(CATransform3DMakeRotation(.pi / 2, 0, 0, 1), size, size, 1)
                let opacity = CAKeyframeAnimation(keyPath: "opacity")
                opacity.values = [0, 1, 0]
                opacity.keyTimes = [0, 0.3, 1]
                opacity.timingFunctions = [Self.linear, Self.linear]
                Self.run(layer, [opacity, Self.basic("transform.scale", 0.2 * size, size),
                                 Self.basic("transform.rotation.z", 0, CGFloat.pi / 2)], at: start, duration: starLife)
            }
        case .wave:
            guard let layer = layer(.plain) else { return }
            let bounds = fxHost.bounds
            let end = hypot(max(abs(origin.x - bounds.minX), abs(origin.x - bounds.maxX)),
                            max(abs(origin.y - bounds.minY), abs(origin.y - bounds.maxY)))
            Self.ring(layer, center: origin, size: .zero, endSize: CGSize(width: 2 * end, height: 2 * end),
                      corner: 0, endCorner: end, color: color, stroke: 3, alpha: 0.8, at: now, duration: duration)
        case .ink:
            for i in 0..<burst.primitiveCount {
                guard let layer = layer(.shape, index: i) as? CAShapeLayer else { break }
                let j = jitter(i)
                let width = rect.width * (0.9 + 0.7 * j)
                let height = width * (0.8 + 0.4 * j)
                layer.bounds = CGRect(x: -width / 2, y: -height / 2, width: width, height: height)
                layer.path = CGPath(ellipseIn: layer.bounds, transform: nil)
                layer.fillColor = color
                layer.position = origin
                layer.transform = CATransform3DScale(CATransform3DMakeRotation(j * 2 * .pi, 0, 0, 1), 1.3, 1.3, 1)
                let scale = Self.basic("transform.scale", 0.2, 1.3)
                scale.duration = TimeInterval(fx.lifetime(2.4)) / 1_000
                Self.run(layer, [scale, fade(0.35)], at: now, duration: duration)
            }
        case .bubble, .charFly:
            guard let glyph, let font, let layer = layer(.text) as? CATextLayer else { return }
            let end = target ?? CGPoint(x: center.x, y: center.y - 40)
            let scale: CGFloat = burst.overlay == .bubble ? 1.4 : 0.6
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(cgColor: color)]
            let size = (glyph as NSString).size(withAttributes: attributes)
            layer.string = NSAttributedString(string: glyph, attributes: attributes)
            layer.alignmentMode = .center
            layer.contentsScale = contentsScale
            layer.bounds.size = CGSize(width: ceil(size.width), height: ceil(size.height))
            layer.position = end
            layer.transform = CATransform3DMakeScale(scale, scale, 1)
            Self.run(layer, [Self.move(from: center, to: end, timing: target == nil ? Self.linear : Self.easeOut),
                             Self.basic("transform.scale", 1, scale), fade()], at: now, duration: duration)
        }
    }

    private func acquire(_ kind: KeyTaoIOSOverlayLayerSlots.Kind, burst: KeyTaoIOSOverlayBursts.Burst,
                         index: Int, expiry: TimeInterval, now: TimeInterval) -> CALayer? {
        guard let slot = slots.acquire(kind: kind, burstID: burst.id, expiry: expiry, now: now) else { return nil }
        let previous = slot < layers.count ? layers[slot] : nil
        let layer: CALayer
        switch kind {
        case .plain: layer = previous.flatMap { type(of: $0) == CALayer.self ? $0 : nil } ?? CALayer()
        case .shape: layer = (previous as? CAShapeLayer) ?? CAShapeLayer()
        case .text: layer = (previous as? CATextLayer) ?? CATextLayer()
        }
        if previous !== layer {
            previous?.removeFromSuperlayer()
            if previous == nil { layers.append(layer) } else { layers[slot] = layer }
            fxHost.addSublayer(layer)
        }
        layer.removeAllAnimations()
        layer.opacity = 0
        layer.bounds = .zero
        layer.cornerRadius = 0
        layer.borderWidth = 0
        layer.backgroundColor = nil
        layer.transform = CATransform3DIdentity
        layer.zPosition = CGFloat(burst.id) * 12 + CGFloat(index)
        return layer
    }

    private static func basic(_ path: String, _ from: Any, _ to: Any,
                              timing: CAMediaTimingFunction = linear) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: path)
        animation.fromValue = from
        animation.toValue = to
        animation.timingFunction = timing
        return animation
    }

    private static func move(from: CGPoint, to: CGPoint, timing: CAMediaTimingFunction) -> CABasicAnimation {
        basic("position", NSValue(cgPoint: from), NSValue(cgPoint: to), timing: timing)
    }

    private static func run(_ layer: CALayer, _ animations: [CAAnimation], at start: TimeInterval, duration: TimeInterval) {
        for animation in animations {
            if animation.duration == 0 { animation.duration = duration }
            animation.preferredFrameRateRange = frameRate
            animation.fillMode = .both
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.beginTime = layer.convertTime(start, from: nil)
        group.duration = duration
        group.timingFunction = linear
        group.fillMode = .backwards
        group.preferredFrameRateRange = frameRate
        layer.add(group, forKey: "keytao.fx.overlay")
    }

    private static func ring(_ layer: CALayer, center: CGPoint, size: CGSize, endSize: CGSize, corner: CGFloat,
                             endCorner: CGFloat, color: CGColor, stroke: CGFloat, alpha: CGFloat,
                             at start: TimeInterval, duration: TimeInterval) {
        // A border is inset, so its outer edge extends half a stroke beyond the preview path.
        let from = CGRect(x: 0, y: 0, width: size.width + stroke, height: size.height + stroke)
        let to = CGRect(x: 0, y: 0, width: endSize.width + stroke, height: endSize.height + stroke)
        layer.position = center
        layer.bounds = to
        layer.cornerRadius = endCorner + stroke / 2
        layer.borderColor = color
        layer.borderWidth = stroke
        run(layer, [basic("bounds", NSValue(cgRect: from), NSValue(cgRect: to)),
                    basic("cornerRadius", corner + stroke / 2, layer.cornerRadius), basic("opacity", alpha, 0)],
            at: start, duration: duration)
    }
}
