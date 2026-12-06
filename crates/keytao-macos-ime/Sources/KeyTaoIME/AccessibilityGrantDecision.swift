enum AccessibilityGrantDecision: Equatable {
    case none, prompt, restart

    init(
        hadPostEventAccessAtLaunch: Bool, wasTrusted: Bool, trusted: Bool,
        postEventAccess: Bool, correctionTriggered: Bool = false
    ) {
        let justGranted = !hadPostEventAccessAtLaunch && !wasTrusted
        let correctionNeedsFreshProcess = correctionTriggered && !postEventAccess
        if trusted && (justGranted || correctionNeedsFreshProcess) {
            self = .restart
        } else if !trusted && !postEventAccess {
            self = .prompt
        } else {
            self = .none
        }
    }
}
