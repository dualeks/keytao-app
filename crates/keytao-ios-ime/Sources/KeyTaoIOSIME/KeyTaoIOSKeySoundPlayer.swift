import Foundation
#if canImport(AVFoundation) && canImport(UIKit)
import AVFoundation
import UIKit
#endif

public enum KeyTaoKeySoundSlot: String, CaseIterable {
    case standard
    case delete
    case space
    case `return`
}

/// Low-latency custom keypress sound player for the iOS Keyboard Extension.
///
/// Design constraints for keyboard extensions:
/// - Only activates when `hasFullAccess` is granted, `keySoundEnabled` is true,
///   and `keySoundProfile == "custom"` with at least one valid file under
///   `<AppGroupContainer>/keytao/key-sounds/`.
/// - Uses `AVAudioSession.Category.ambient` with `.mixWithOthers` so it always
///   respects the hardware silent switch and never interrupts background audio.
/// - Pre-decodes clips into bounded `AVAudioPCMBuffer` instances (<= 1.5s,
///   <= 1 MiB decoded PCM per slot) to stay safely inside iOS extension Jetsam
///   memory budgets, and releases immediately on memory warning / disappear.
final class KeyTaoIOSKeySoundPlayer {
    #if canImport(AVFoundation) && canImport(UIKit)
    private static let maxAudioFileBytes: Int = 2 * 1024 * 1024
    private static let maxDurationSeconds: Double = 1.5
    private static let maxDecodedPCMBytes: Int = 1024 * 1024
    private static let voicePoolSize: Int = 4

    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var players: [AVAudioPlayerNode] = []
    private var nextVoiceIndex: Int = 0
    private var buffers: [KeyTaoKeySoundSlot: AVAudioPCMBuffer] = [:]
    private var loadedSignature: String?
    private var outputFormat: AVAudioFormat?
    #endif

    private static let builtinProfiles: Set<String> = [
        "mechanical_blue",
        "mechanical_brown",
        "mahjong_thock",
        "typewriter",
        "waterdrop",
    ]
    private var systemSlots: Set<KeyTaoKeySoundSlot> = []

    static func sanitizeFilename(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed.count <= 128,
              !trimmed.contains("/"),
              !trimmed.contains("\\"),
              !trimmed.contains(".."),
              !trimmed.hasPrefix(".") else {
            return nil
        }
        if trimmed == "system" {
            return "system"
        }
        if trimmed.hasPrefix("builtin:") {
            let parts = trimmed.dropFirst("builtin:".count).split(separator: ":").map(String.init)
            guard let prof = parts.first, builtinProfiles.contains(prof) else { return nil }
            if parts.count == 1 { return "builtin:\(prof)" }
            if parts.count == 2, KeyTaoKeySoundSlot(rawValue: parts[1]) != nil {
                return "builtin:\(prof):\(parts[1])"
            }
            return nil
        }
        return trimmed
    }

    private static func resolveSelection(_ selection: String, targetSlot: KeyTaoKeySoundSlot) -> String? {
        if selection == "system" {
            return nil
        }
        if selection.hasPrefix("builtin:") {
            let parts = selection.dropFirst("builtin:".count).split(separator: ":").map(String.init)
            guard let prof = parts.first, builtinProfiles.contains(prof) else { return nil }
            let srcSlot = (parts.count >= 2 ? KeyTaoKeySoundSlot(rawValue: parts[1]) : nil) ?? targetSlot
            return "builtin-\(prof)-\(srcSlot.rawValue).wav"
        }
        return selection
    }

    func update(userRoot: URL, config: KeyTaoIOSImeConfig, fullAccess: Bool) {
        #if canImport(AVFoundation) && canImport(UIKit)
        lock.lock()
        defer { lock.unlock() }

        guard fullAccess, config.keySoundEnabled else {
            releaseLocked()
            return
        }

        let soundsDir = userRoot.appendingPathComponent("key-sounds", isDirectory: true)
        let overrides: [KeyTaoKeySoundSlot: String?] = [
            .standard: Self.sanitizeFilename(config.keySoundCustomStandard),
            .delete: Self.sanitizeFilename(config.keySoundCustomDelete),
            .space: Self.sanitizeFilename(config.keySoundCustomSpace),
            .return: Self.sanitizeFilename(config.keySoundCustomReturn),
        ]
        var rawSlots: [(KeyTaoKeySoundSlot, String?)] = []
        var nextSystemSlots: Set<KeyTaoKeySoundSlot> = []
        for slot in KeyTaoKeySoundSlot.allCases {
            if let ov = overrides[slot] ?? nil {
                if let fname = Self.resolveSelection(ov, targetSlot: slot) {
                    rawSlots.append((slot, fname))
                } else {
                    nextSystemSlots.insert(slot)
                    rawSlots.append((slot, nil))
                }
            } else if config.keySoundProfile == "custom" {
                if let stdOv = overrides[.standard] ?? nil,
                   let fname = Self.resolveSelection(stdOv, targetSlot: slot) {
                    rawSlots.append((slot, fname))
                } else {
                    nextSystemSlots.insert(slot)
                    rawSlots.append((slot, nil))
                }
            } else if Self.builtinProfiles.contains(config.keySoundProfile) {
                rawSlots.append((slot, "builtin-\(config.keySoundProfile)-\(slot.rawValue).wav"))
            } else {
                nextSystemSlots.insert(slot)
                rawSlots.append((slot, nil))
            }
        }
        let fm = FileManager.default
        var resolved: [KeyTaoKeySoundSlot: (URL, Int, Date)] = [:]
        var sigParts: [String] = [soundsDir.path]
        for (slot, name) in rawSlots {
            guard let name else {
                sigParts.append("\(slot.rawValue)=\(nextSystemSlots.contains(slot) ? "system" : "")")
                continue
            }
            let url = soundsDir.appendingPathComponent(name)
            guard let attrs = try? fm.attributesOfItem(atPath: url.path),
                  let size = (attrs[.size] as? NSNumber)?.intValue,
                  size >= 12,
                  size <= Self.maxAudioFileBytes else {
                sigParts.append("\(slot.rawValue)=")
                continue
            }
            let mtime = (attrs[.modificationDate] as? Date) ?? Date(timeIntervalSince1970: 0)
            resolved[slot] = (url, size, mtime)
            sigParts.append("\(slot.rawValue)=\(name):\(size):\(Int(mtime.timeIntervalSince1970))")
        }

        guard !resolved.isEmpty else {
            releaseLocked()
            return
        }

        let signature = sigParts.joined(separator: "|")
        if signature == loadedSignature, engine != nil {
            return
        }

        releaseLocked()

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.ambient, options: [.mixWithOthers])
        } catch {
            return
        }

        var decoded: [KeyTaoKeySoundSlot: AVAudioPCMBuffer] = [:]
        var cachedByPath: [String: AVAudioPCMBuffer] = [:]
        var commonFormat: AVAudioFormat?

        for (slot, entry) in resolved {
            let path = entry.0.path
            if let existing = cachedByPath[path] {
                decoded[slot] = existing
                continue
            }
            guard let buffer = Self.decodeBoundedBuffer(url: entry.0, targetFormat: commonFormat) else {
                continue
            }
            if commonFormat == nil {
                commonFormat = buffer.format
            }
            cachedByPath[path] = buffer
            decoded[slot] = buffer
        }

        guard !decoded.isEmpty, let format = commonFormat else {
            return
        }

        let newEngine = AVAudioEngine()
        var newPlayers: [AVAudioPlayerNode] = []
        for _ in 0..<Self.voicePoolSize {
            let node = AVAudioPlayerNode()
            newEngine.attach(node)
            newEngine.connect(node, to: newEngine.mainMixerNode, format: format)
            newPlayers.append(node)
        }
        newEngine.prepare()

        self.engine = newEngine
        self.players = newPlayers
        self.buffers = decoded
        self.systemSlots = nextSystemSlots
        self.outputFormat = format
        self.loadedSignature = signature
        self.nextVoiceIndex = 0
        #endif
    }

    func play(slot: KeyTaoKeySoundSlot, volume: Float) -> Bool {
        #if canImport(AVFoundation) && canImport(UIKit)
        lock.lock()
        defer { lock.unlock() }

        guard let engine, !players.isEmpty else {
            return false
        }
        if systemSlots.contains(slot) {
            return false
        }
        guard let buffer = buffers[slot] ?? buffers[.standard] else {
            return false
        }
        let clamped = max(0, min(1, volume))
        if clamped <= 0 {
            return true
        }
        if !engine.isRunning {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.ambient, options: [.mixWithOthers])
                try session.setActive(true)
                try engine.start()
            } catch {
                return false
            }
        }
        let player = players[nextVoiceIndex % players.count]
        nextVoiceIndex = (nextVoiceIndex + 1) % players.count
        player.volume = clamped
        player.stop()
        player.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        player.play()
        return true
        #else
        return false
        #endif
    }

    func release() {
        #if canImport(AVFoundation) && canImport(UIKit)
        lock.lock()
        defer { lock.unlock() }
        releaseLocked()
        #endif
    }

    #if canImport(AVFoundation) && canImport(UIKit)
    private func releaseLocked() {
        for player in players {
            player.stop()
        }
        engine?.stop()
        engine = nil
        players.removeAll()
        buffers.removeAll()
        systemSlots.removeAll()
        outputFormat = nil
        loadedSignature = nil
        nextVoiceIndex = 0
    }

    private static func decodeBoundedBuffer(url: URL, targetFormat: AVAudioFormat?) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url) else {
            return nil
        }
        let fileFormat = file.processingFormat
        let sampleRate = max(8000.0, fileFormat.sampleRate)
        let channels = max(1, Int(fileFormat.channelCount))
        let maxFramesByTime = AVAudioFrameCount(sampleRate * maxDurationSeconds)
        let bytesPerFrame = max(4, channels * 4)
        let maxFramesByMem = AVAudioFrameCount(maxDecodedPCMBytes / bytesPerFrame)
        let fileFrames = file.length > 0 ? AVAudioFrameCount(min(Int64(UInt32.max), file.length)) : 0
        let framesToRead = min(fileFrames, min(maxFramesByTime, maxFramesByMem))
        guard framesToRead > 0,
              let rawBuffer = AVAudioPCMBuffer(pcmFormat: fileFormat, frameCapacity: framesToRead) else {
            return nil
        }
        do {
            try file.read(into: rawBuffer, frameCount: framesToRead)
        } catch {
            return nil
        }
        guard rawBuffer.frameLength > 0 else {
            return nil
        }
        guard let targetFormat, !fileFormat.isEqual(targetFormat) else {
            return rawBuffer
        }
        guard let converter = AVAudioConverter(from: fileFormat, to: targetFormat) else {
            return nil
        }
        let ratio = targetFormat.sampleRate / sampleRate
        let outCapacity = AVAudioFrameCount(ceil(Double(rawBuffer.frameLength) * ratio)) + 16
        guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCapacity) else {
            return nil
        }
        var consumed = false
        var convError: NSError?
        converter.convert(to: converted, error: &convError) { _, outStatus in
            if consumed {
                outStatus.pointee = .endOfStream
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return rawBuffer
        }
        if convError != nil || converted.frameLength == 0 {
            return nil
        }
        return converted
    }
    #endif
}
