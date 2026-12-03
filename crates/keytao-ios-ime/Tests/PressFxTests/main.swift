import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        print("FAIL: \(message)")
        exit(1)
    }
}

let invalid = KeyTaoIOSPressFx(effect: "Scale", overlay: "glow", neighbors: "wave", duration: .nan)
expect(invalid.body == .sink && invalid.overlay == .none && invalid.neighbors == .none,
       "unknown effects fail closed")
expect(invalid.duration == 80 && KeyTaoIOSPressFx().duration == 80, "NaN and absent durations default to 80 ms")
expect(KeyTaoIOSPressFx(duration: -1).duration == 0 && KeyTaoIOSPressFx(duration: 201).duration == 200,
       "out-of-range durations are clamped")

let fx = KeyTaoIOSPressFx(effect: "ripple", overlay: "ring", neighbors: "avoid", duration: 200)
expect(fx.body == .ripple && fx.overlay == .ring && fx.neighbors == .avoid, "known effect names decode")
expect(KeyTaoIOSPressFx(duration: 60).lifetime(1.6) == 120, "short lifetimes hit the 120 ms floor")
expect(KeyTaoIOSPressFx().lifetime(2.5) == 200, "interior lifetime uses the factor")
expect(fx.lifetime(3) == 600 && KeyTaoIOSPressFx(duration: 0).lifetime(3) == 0,
       "lifetime reaches at most 600 ms and zero duration stays instant")

let slots = KeyTaoIOSPressSlots()
func press(_ key: Int, at time: TimeInterval) -> (acquired: Bool, evicted: Int?) {
    slots.acquire(keyIndex: key, fx: fx, origin: CGPoint(x: time, y: 2), now: time, pressCounter: key)
}

for key in 0..<4 {
    expect(press(key, at: 1 + Double(key) / 100).acquired, "first four keys get a body slot")
}
expect(!press(4, at: 1.04).acquired, "a fifth held key must fall back to plain sink")
slots.enqueueRelease(keyIndex: 2, time: 1.05)
slots.enqueueRelease(keyIndex: 1, time: 1.06)
let next = press(4, at: 1.07)
expect(next.acquired && next.evicted == 2 && slots.state(for: 2) == nil,
       "the oldest queued release is evicted before held keys or newer releases")
expect(slots.state(for: 0) != nil && slots.state(for: 3) != nil, "held keys survive eviction")

slots.enqueueRelease(keyIndex: 4, time: 1.08)
expect(press(4, at: 1.09).acquired, "an immediate re-press replaces the same slot")
slots.drainReleases()
expect(slots.state(for: 4)?.releaseTime == nil, "an old release cannot end a newer press")
expect(slots.state(for: 4)?.origin.x == 1.09, "re-press captures the new origin")

var queue = KeyTaoIOSPressReleaseQueue()
for key in 0..<10 {
    queue.append(keyIndex: key, time: Double(key))
}
for key in 2..<10 {
    expect(queue.popFirst()?.keyIndex == key, "the release queue retains the newest eight in FIFO order")
}
expect(queue.popFirst() == nil, "the ring is empty after eight pops")

slots.enqueueRelease(keyIndex: 0, time: 1.10)
for key in 10..<18 {
    slots.enqueueRelease(keyIndex: key, time: 1.11 + Double(key) / 100)
}
slots.drainReleases()
expect(slots.state(for: 0)?.releaseTime == 1.10 && slots.state(for: 3)?.releaseTime == nil,
       "a dropped release is reconciled without ending a held press")
expect(!slots.advance(now: 2, invalidate: { _ in }), "settled held slots and ended releases need no frames")
expect(slots.state(for: 0) == nil && slots.state(for: 1) == nil, "expired releases free their slots")

slots.clear()
for key in 0..<4 { _ = press(key, at: 2 + Double(key) / 100) }
slots.enqueueRelease(keyIndex: 2, time: 2.05)
slots.enqueueRelease(keyIndex: 1, time: 2.06)
for key in 10..<18 { slots.enqueueRelease(keyIndex: key, time: 2.07 + Double(key) / 100) }
expect(press(4, at: 2.25).evicted == 2, "the exact oldest release is replaced after ring overflow")
expect(press(1, at: 2.26).acquired && slots.state(for: 1)?.origin.x == 2.26,
       "re-press captures a new origin even after its release drops out of the ring")
slots.drainReleases()
expect(slots.state(for: 1)?.releaseTime == nil, "a displaced release cannot end a new press")

slots.clear()
let bounce = KeyTaoIOSPressFx(effect: "bounce", duration: 200)
_ = slots.acquire(keyIndex: 0, fx: bounce, origin: CGPoint(x: 0, y: 0), now: 3, pressCounter: 0)
slots.advance(now: 3.21, invalidate: { _ in })
expect(slots.state(for: 0)?.scale(horizontal: true) == 0.9, "bounce compresses fully while held")
slots.enqueueRelease(keyIndex: 0, time: 3.25)
slots.drainReleases()
slots.advance(now: 3.37, invalidate: { _ in })
expect((slots.state(for: 0)?.scale(horizontal: true) ?? 1) > 1, "bounce overshoots on release")

var bursts = KeyTaoIOSOverlayBursts()
let confetti = KeyTaoIOSPressFx(overlay: "confetti", duration: 200)
func addBurst(_ fx: KeyTaoIOSPressFx, at now: TimeInterval) -> KeyTaoIOSOverlayBursts.Insertion {
    bursts.insert(fx, now: now)!
}
let first = addBurst(confetti, at: 4).burst
for index in 1..<6 { _ = addBurst(confetti, at: 4 + Double(index) / 100) }
expect(bursts.count == 6 && bursts.primitiveCount == 72, "six confetti bursts fill the primitive budget")
let seventh = addBurst(confetti, at: 4.06)
expect(seventh.evicted?.id == first.id && bursts.count == 6 && bursts.primitiveCount == 72,
       "the seventh burst evicts the oldest, keeping both caps")

bursts.clear()
let wave = KeyTaoIOSPressFx(overlay: "wave", duration: 200)
let oldWave = addBurst(wave, at: 5).burst
_ = addBurst(confetti, at: 5.01)
let newWave = addBurst(wave, at: 5.02)
expect(newWave.evicted?.id == oldWave.id && bursts.count == 2 && bursts.primitiveCount == 13,
       "a wave replaces the old wave and leaves other bursts live")
let afterExpiry = addBurst(wave, at: 6)
expect(afterExpiry.evicted == nil && bursts.count == 1, "expired bursts do not count against either cap")

var pool = KeyTaoIOSOverlayLayerSlots()
for index in 0..<80 {
    expect(pool.acquire(kind: .shape, burstID: 1, expiry: 8, now: 7) == index, "pool allocates up to 80 slots")
}
expect(pool.acquire(kind: .shape, burstID: 2, expiry: 9, now: 7) == nil, "pool has a hard cap of 80 slots")
expect(pool.acquire(kind: .text, burstID: 2, expiry: 9, now: 8) == 0, "an expired slot can be reused across layer kinds")
var releasedLayers = 0
pool.release(burstID: 1) { _ in releasedLayers += 1 }
expect(releasedLayers == 79, "eviction releases only the corresponding burst's layers")

print("Press FX parsing, body cap, release ring, bounce timeline, burst caps, wave replacement and layer pool passed")
