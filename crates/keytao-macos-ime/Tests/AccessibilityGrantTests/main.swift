func decision(
    launchedWithPostAccess: Bool = false,
    wasTrusted: Bool = false,
    trusted: Bool = false,
    postEventAccess: Bool = false,
    correctionTriggered: Bool = false
) -> AccessibilityGrantDecision {
    AccessibilityGrantDecision(
        hadPostEventAccessAtLaunch: launchedWithPostAccess,
        wasTrusted: wasTrusted, trusted: trusted, postEventAccess: postEventAccess,
        correctionTriggered: correctionTriggered
    )
}

precondition(decision() == .prompt)
precondition(decision(trusted: true) == .restart)
precondition(decision(wasTrusted: true, trusted: true) == .none)
precondition(decision(wasTrusted: true, trusted: true, correctionTriggered: true) == .restart)
precondition(decision(wasTrusted: true, trusted: true, postEventAccess: true, correctionTriggered: true) == .none)
precondition(decision(launchedWithPostAccess: true, trusted: true, postEventAccess: true) == .none)
precondition(decision(postEventAccess: true) == .none)
print("Accessibility grant decision tests passed")
