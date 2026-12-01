import Foundation

struct KeyTaoIOSAppGroup {
    private static let defaultIdentifier = "group.ink.rea.keytao-app"
    private static let keyboardSuffix = ".keyboard"

    let identifier: String
    let container: URL

    var userRoot: URL {
        container.appendingPathComponent("keytao", isDirectory: true)
    }

    var defaults: UserDefaults? {
        UserDefaults(suiteName: identifier)
    }

    static func resolve(
        bundle: Bundle = .main,
        containerURL: (String) -> URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:)
    ) -> Self? {
        var candidates = [defaultIdentifier]
        if let configured = bundle.object(forInfoDictionaryKey: "KeyTaoAppGroupIdentifier") as? String {
            candidates = [configured]
        } else {
            if let bundleID = bundle.bundleIdentifier {
                let appID = bundle.bundleURL.pathExtension == "appex" && bundleID.hasSuffix(keyboardSuffix)
                    ? String(bundleID.dropLast(keyboardSuffix.count))
                    : bundleID
                let groupID = "group." + appID
                if groupID != defaultIdentifier {
                    candidates.append(groupID)
                }
            }
            if let groups = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
                candidates += groups.filter { $0.hasPrefix(defaultIdentifier + ".") && !candidates.contains($0) }.sorted()
            }
        }

        for identifier in candidates where identifier.hasPrefix("group.") {
            if let container = containerURL(identifier) {
                return Self(identifier: identifier, container: container)
            }
        }
        return nil
    }
}
