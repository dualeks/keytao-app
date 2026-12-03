import Foundation

struct KeyTaoIOSPressFx {
    enum Body: String {
        case none, sink, scale, bounce, jelly, lift, glow, flash, ripple, outline, labelPop, colorCycle
    }

    enum Overlay: String {
        case none, ring, sparkle, confetti, stars, bubble, wave, ink, charFly
    }

    enum Neighbors: String {
        case none, avoid, shrink, domino, shake
    }

    struct Color {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
        let alpha: CGFloat
    }

    let body: Body
    let overlay: Overlay
    let neighbors: Neighbors
    let duration: CGFloat
    let color: Color?

    init(
        effect: String? = nil, overlay: String? = nil, neighbors: String? = nil,
        duration: CGFloat? = nil, color: Color? = nil
    ) {
        body = effect.flatMap(Body.init(rawValue:)) ?? .sink
        self.overlay = overlay.flatMap(Overlay.init(rawValue:)) ?? .none
        self.neighbors = neighbors.flatMap(Neighbors.init(rawValue:)) ?? .none
        let milliseconds = duration ?? 80
        self.duration = milliseconds.isNaN ? 80 : min(max(milliseconds, 0), 200)
        self.color = color
    }

    func lifetime(_ multiplier: CGFloat) -> CGFloat {
        duration == 0 ? 0 : min(max(multiplier * duration, 120), 600)
    }

    static let jitter: [CGFloat] = [0.12, 0.83, 0.45, 0.67, 0.29, 0.91, 0.05, 0.58, 0.36, 0.74, 0.18, 0.97]

    static func ease(_ t: CGFloat) -> CGFloat {
        let u = 1 - t
        return 1 - u * u * u
    }

    static func back(_ t: CGFloat) -> CGFloat {
        let u = t - 1
        return 1 + (2.70158 * u + 1.70158) * u * u
    }
}

struct KeyTaoIOSOverlayBursts {
    struct Burst {
        let id: Int
        let overlay: KeyTaoIOSPressFx.Overlay
        let primitiveCount: Int
        let duration: TimeInterval
        let expiry: TimeInterval
    }

    struct Insertion {
        let burst: Burst
        let evicted: Burst?
    }

    private var active: [Burst] = []
    private var nextID = 0

    init() { active.reserveCapacity(6) }

    var count: Int { active.count }
    var primitiveCount: Int { active.reduce(0) { $0 + $1.primitiveCount } }

    mutating func insert(_ fx: KeyTaoIOSPressFx, now: TimeInterval) -> Insertion? {
        guard fx.duration > 0 else { return nil }
        let count: Int
        let milliseconds: CGFloat
        switch fx.overlay {
        case .none: return nil
        case .ring: (count, milliseconds) = (1, fx.lifetime(1.8))
        case .sparkle: (count, milliseconds) = (8, fx.lifetime(2.2))
        case .confetti: (count, milliseconds) = (12, fx.lifetime(2.2))
        case .stars: (count, milliseconds) = (5, max(120, fx.lifetime(2.4) - 160) + 160)
        case .bubble, .wave: (count, milliseconds) = (1, fx.lifetime(3))
        case .ink: (count, milliseconds) = (3, fx.lifetime(3))
        case .charFly: (count, milliseconds) = (1, fx.lifetime(2.5))
        }
        active.removeAll { $0.expiry <= now }
        var evicted: Burst?
        if fx.overlay == .wave, let index = active.firstIndex(where: { $0.overlay == .wave }) {
            evicted = active.remove(at: index)
        }
        if active.count == 6 || primitiveCount + count > 72 { evicted = active.removeFirst() }
        let duration = TimeInterval(milliseconds) / 1_000
        nextID += 1
        let burst = Burst(id: nextID, overlay: fx.overlay, primitiveCount: count,
                          duration: duration, expiry: now + duration)
        active.append(burst)
        return Insertion(burst: burst, evicted: evicted)
    }

    mutating func clear() { active.removeAll(keepingCapacity: true) }
}

struct KeyTaoIOSOverlayLayerSlots {
    enum Kind { case plain, shape, text }

    private struct Slot {
        let kind: Kind
        let burstID: Int
        var expiry: TimeInterval
    }

    private var slots = [Slot?](repeating: nil, count: 80)

    mutating func acquire(kind: Kind, burstID: Int, expiry: TimeInterval, now: TimeInterval) -> Int? {
        var firstFree: Int?
        for index in slots.indices {
            guard let slot = slots[index] else {
                if firstFree == nil { firstFree = index }
                break
            }
            if slot.expiry <= now {
                if firstFree == nil { firstFree = index }
                if slot.kind == kind {
                    firstFree = index
                    break
                }
            }
        }
        guard let index = firstFree else { return nil }
        slots[index] = Slot(kind: kind, burstID: burstID, expiry: expiry)
        return index
    }

    mutating func release(burstID: Int, hide: (Int) -> Void) {
        for index in slots.indices where slots[index]?.burstID == burstID {
            slots[index]?.expiry = 0
            hide(index)
        }
    }
}

struct KeyPressAnimationState {
    private(set) var progress: CGFloat
    private(set) var target: CGFloat = 1
    let downTime: TimeInterval
    private(set) var releaseTime: TimeInterval?
    let origin: CGPoint
    let fx: KeyTaoIOSPressFx
    let pressCounter: Int

    private let startProgress: CGFloat
    private var run: CGFloat = 0
    private var decay: CGFloat = 0
    private var needsDisplay = true

    fileprivate init(fx: KeyTaoIOSPressFx, origin: CGPoint, downTime: TimeInterval, pressCounter: Int, startProgress: CGFloat) {
        self.fx = fx
        self.origin = origin
        self.downTime = downTime
        self.pressCounter = pressCounter
        self.startProgress = startProgress
        progress = startProgress
    }

    var swapFill: Bool {
        target == 1 && (fx.body == .none || fx.body == .sink || fx.body == .scale)
    }

    var swapForeground: Bool { swapFill || fx.body == .ripple }

    var drawOnTop: Bool {
        switch fx.body {
        case .jelly, .labelPop: return run > 0 && run < 1
        case .sink, .scale, .bounce, .lift: return progress != 0
        case .glow: return fx.color != nil && progress > 0
        default: return false
        }
    }

    var offsetY: CGFloat {
        switch fx.body {
        case .sink: return progress
        case .lift: return -3 * progress
        default: return 0
        }
    }

    func scale(horizontal: Bool) -> CGFloat {
        switch fx.body {
        case .scale: return 1 - 0.08 * progress
        case .bounce: return 1 - 0.10 * progress
        case .jelly:
            let first: CGFloat = horizontal ? 1.18 : 0.82
            let second: CGFloat = horizontal ? 0.90 : 1.10
            let third: CGFloat = horizontal ? 1.05 : 0.95
            if run < 0.3 { return mix(1, first, run / 0.3) }
            if run < 0.5 { return mix(first, second, (run - 0.3) / 0.2) }
            if run < 0.7 { return mix(second, third, (run - 0.5) / 0.2) }
            return mix(third, 1, (run - 0.7) / 0.3)
        default: return 1
        }
    }

    var flashOpacity: CGFloat { 0.6 * (1 - run) }
    var outlineWidth: CGFloat { 2.5 * progress }
    var labelEnvelope: CGFloat { run < 1 ? sin(.pi * run) : 0 }
    var colorCycleMix: CGFloat { decay }
    var rippleOpacity: CGFloat { 1 - decay }

    func rippleRadius(in rect: CGRect) -> CGFloat {
        let dx = rect.origin.x - origin.x
        let dy = rect.origin.y - origin.y
        let x = max(abs(dx), abs(dx + rect.size.width))
        let y = max(abs(dy), abs(dy + rect.size.height))
        let amount = releaseTime.map { mix(downAmount(at: $0), 1, KeyTaoIOSPressFx.ease(decay)) } ?? progress
        return hypot(x, y) * amount
    }

    private var runDuration: CGFloat {
        switch fx.body {
        case .jelly: return min(max(2 * fx.duration, 200), 400)
        case .flash: return fx.lifetime(1.6)
        case .labelPop: return min(max(2 * fx.duration, 120), 400)
        default: return 0
        }
    }

    private var releaseDuration: CGFloat {
        switch fx.body {
        case .none, .jelly, .flash, .labelPop: return 0
        case .colorCycle: return min(max(3 * fx.duration, 300), 600)
        default: return fx.duration
        }
    }

    private func downAmount(at now: TimeInterval) -> CGFloat {
        mix(startProgress, 1, KeyTaoIOSPressFx.ease(fraction(now - downTime, fx.duration)))
    }

    fileprivate func amount(at now: TimeInterval) -> CGFloat {
        guard let releaseTime else { return downAmount(at: now) }
        let t = fraction(now - releaseTime, fx.duration)
        let easing = fx.body == .bounce ? KeyTaoIOSPressFx.back(t) : KeyTaoIOSPressFx.ease(t)
        return downAmount(at: releaseTime) * (1 - easing)
    }

    fileprivate mutating func release(at time: TimeInterval) {
        guard releaseTime == nil else { return }
        releaseTime = time
        target = 0
        needsDisplay = true
    }

    fileprivate mutating func advance(to now: TimeInterval) -> (running: Bool, finished: Bool, redraw: Bool) {
        let lifetime = runDuration
        let tracksPressure = lifetime == 0 && fx.body != .none && fx.body != .colorCycle
        let newProgress = tracksPressure ? amount(at: now) : progress
        let newRun = lifetime > 0 ? fraction(now - downTime, lifetime) : 0
        let newDecay = releaseTime.map { fraction(now - $0, releaseDuration) } ?? 0
        let redraw = needsDisplay || newProgress != progress || newRun != run || newDecay != decay
        progress = newProgress
        run = newRun
        decay = newDecay
        needsDisplay = false

        let running: Bool
        if lifetime > 0 {
            running = run < 1
        } else if releaseTime != nil {
            running = decay < 1
        } else {
            running = tracksPressure && progress < 1
        }
        let finished = !running && releaseTime != nil
        return (running, finished, redraw || finished)
    }
}

typealias KeyTaoIOSPressFrame = KeyPressAnimationState

struct KeyTaoIOSPressReleaseQueue {
    struct Release {
        let keyIndex: Int
        let time: TimeInterval
    }

    private var storage = [Release?](repeating: nil, count: 8)
    private var head = 0
    private var count = 0

    var isEmpty: Bool { count == 0 }

    @discardableResult
    mutating func append(keyIndex: Int, time: TimeInterval) -> Release? {
        let displaced = count == storage.count ? popFirst() : nil
        storage[(head + count) % storage.count] = Release(keyIndex: keyIndex, time: time)
        count += 1
        return displaced
    }

    mutating func popFirst() -> Release? {
        guard count > 0 else { return nil }
        let release = storage[head]
        head = (head + 1) % storage.count
        count -= 1
        return release
    }

    func releaseTime(for keyIndex: Int, since downTime: TimeInterval) -> TimeInterval? {
        for offset in 0..<count {
            if let release = storage[(head + offset) % storage.count],
               release.keyIndex == keyIndex, release.time >= downTime {
                return release.time
            }
        }
        return nil
    }

    mutating func clear() {
        head = 0
        count = 0
    }
}

final class KeyTaoIOSPressSlots {
    private struct Slot {
        let keyIndex: Int
        var frame: KeyPressAnimationState
        var displacedReleaseTime: TimeInterval?
    }

    private var slots = [Slot?](repeating: nil, count: 4)
    private var releases = KeyTaoIOSPressReleaseQueue()

    var hasPendingReleases: Bool { !releases.isEmpty }
    var hasSlots: Bool { slots.contains { $0 != nil } }

    func state(for keyIndex: Int) -> KeyTaoIOSPressFrame? {
        index(for: keyIndex).flatMap { slots[$0]?.frame }
    }

    func forEachSlot(_ visit: (Int, KeyTaoIOSPressFrame) -> Void) {
        for case let slot? in slots { visit(slot.keyIndex, slot.frame) }
    }

    func remove(keyIndex: Int) {
        if let index = index(for: keyIndex) { slots[index] = nil }
    }

    func acquire(
        keyIndex: Int, fx: KeyTaoIOSPressFx, origin: CGPoint, now: TimeInterval, pressCounter: Int
    ) -> (acquired: Bool, evicted: Int?) {
        var start: CGFloat = 0
        let destination: Int
        if let index = index(for: keyIndex), let slot = slots[index] {
            guard let releaseTime = pendingRelease(for: slot) else { return (true, nil) }
            var previous = slot.frame
            previous.release(at: releaseTime)
            if fx.body == previous.fx.body && fx.body != .ripple {
                start = min(max(previous.amount(at: now), 0), 1)
            }
            destination = index
        } else if let index = slots.firstIndex(where: { $0 == nil }) {
            destination = index
        } else {
            var oldest: (index: Int, time: TimeInterval)?
            for index in slots.indices {
                guard let slot = slots[index] else { continue }
                guard let time = pendingRelease(for: slot) else { continue }
                if oldest.map({ time < $0.time }) ?? true { oldest = (index, time) }
            }
            guard let oldest else { return (false, nil) }
            destination = oldest.index
        }
        let evicted = slots[destination]?.keyIndex
        slots[destination] = Slot(keyIndex: keyIndex, frame: KeyPressAnimationState(
            fx: fx, origin: origin, downTime: now, pressCounter: pressCounter, startProgress: start
        ))
        return (true, evicted == keyIndex ? nil : evicted)
    }

    func enqueueRelease(keyIndex: Int, time: TimeInterval) {
        guard let dropped = releases.append(keyIndex: keyIndex, time: time),
              let index = index(for: dropped.keyIndex), let slot = slots[index],
              dropped.time >= slot.frame.downTime, slot.displacedReleaseTime == nil else { return }
        // Losing a queued request must not leave its body slot held forever.
        slots[index]?.displacedReleaseTime = dropped.time
    }

    func drainReleases() {
        guard !releases.isEmpty else { return }
        for index in slots.indices {
            guard let time = slots[index]?.displacedReleaseTime else { continue }
            slots[index]?.frame.release(at: time)
            slots[index]?.displacedReleaseTime = nil
        }
        while let release = releases.popFirst() {
            guard let index = index(for: release.keyIndex), let slot = slots[index],
                  release.time >= slot.frame.downTime else { continue }
            slots[index]?.frame.release(at: release.time)
        }
    }

    @discardableResult
    func advance(now: TimeInterval, invalidate: (Int) -> Void) -> Bool {
        var running = false
        for index in slots.indices {
            guard let keyIndex = slots[index]?.keyIndex, let step = slots[index]?.frame.advance(to: now) else { continue }
            if step.finished { slots[index] = nil }
            if step.redraw { invalidate(keyIndex) }
            running = running || step.running
        }
        return running
    }

    func clear() {
        for index in slots.indices { slots[index] = nil }
        releases.clear()
    }

    private func index(for keyIndex: Int) -> Int? {
        slots.firstIndex { $0?.keyIndex == keyIndex }
    }

    private func pendingRelease(for slot: Slot) -> TimeInterval? {
        slot.frame.releaseTime ?? slot.displacedReleaseTime
            ?? releases.releaseTime(for: slot.keyIndex, since: slot.frame.downTime)
    }
}

private func fraction(_ time: TimeInterval, _ duration: CGFloat) -> CGFloat {
    duration > 0 ? min(max(CGFloat(time * 1000) / duration, 0), 1) : 1
}

private func mix(_ from: CGFloat, _ to: CGFloat, _ amount: CGFloat) -> CGFloat {
    from + (to - from) * amount
}
