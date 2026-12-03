import Foundation

/// Decides whether the deployment hint needs its refresh timer.
///
/// Once a "正在部署…" hint was shown the core still owes 部署成功/部署失败, but it
/// can report nil in between (a usable session filters the stale in-progress
/// hint), so keep refreshing until an outcome appears or input resets.
struct KeyTaoDeploymentHintPolling {
    // ponytail: 600 s of 4 Hz refreshes if the core drops its request without an outcome;
    // expose hint_requested over FFI if that ever matters.
    static let outcomeWait: TimeInterval = 600

    private var awaitingOutcomeUntil: TimeInterval?

    mutating func needsRefresh(coreHint: String?, blocksInput: Bool, now: TimeInterval) -> Bool {
        if let coreHint {
            // Same prefix as core visible_hint: display_hint expands it to the progress message.
            awaitingOutcomeUntil = coreHint.hasPrefix("正在部署") ? now + Self.outcomeWait : nil
        }
        return coreHint != nil || blocksInput || awaitingOutcomeUntil.map { now < $0 } == true
    }

    mutating func inputReset() {
        awaitingOutcomeUntil = nil
    }
}
