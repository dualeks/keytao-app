import Foundation

let fileManager = FileManager.default
let fixtureRoot = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
defer { try? fileManager.removeItem(at: fixtureRoot) }

func makeBundle(
    _ identifier: String,
    keyboard: Bool = false,
    metadata: [String: Any] = [:]
) throws -> Bundle {
    let url = fixtureRoot.appendingPathComponent(UUID().uuidString + (keyboard ? ".appex" : ".app"))
    try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    var info = metadata
    info["CFBundleIdentifier"] = identifier
    let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
    try plist.write(to: url.appendingPathComponent("Info.plist"))
    return Bundle(url: url)!
}

func check(_ bundle: Bundle, entitledGroups: Set<String>, expected: String?) {
    let resolved = KeyTaoIOSAppGroup.resolve(bundle: bundle) { identifier in
        entitledGroups.contains(identifier) ? fixtureRoot.appendingPathComponent(identifier) : nil
    }
    precondition(resolved?.identifier == expected, "Unexpected App Group for \(bundle.bundleIdentifier ?? "")")
    if let expected {
        precondition(resolved?.userRoot.path == fixtureRoot.appendingPathComponent(expected + "/keytao").path)
    }
}

let official = "group.ink.rea.keytao-app"
let resigned = official + ".1234567890"
check(try makeBundle("ink.rea.keytao-app"), entitledGroups: [official], expected: official)
check(try makeBundle("ink.rea.keytao-app.keyboard", keyboard: true), entitledGroups: [official], expected: official)
check(try makeBundle("ink.rea.keytao-app.1234567890"), entitledGroups: [resigned], expected: resigned)
check(
    try makeBundle("ink.rea.keytao-app.1234567890.keyboard", keyboard: true),
    entitledGroups: [resigned],
    expected: resigned
)

let unrelated = "group.com.example.other"
let remappedBundle = try makeBundle("com.example.keytao", metadata: ["ALTAppGroups": [unrelated, resigned]])
check(remappedBundle, entitledGroups: [official, resigned], expected: official)
check(remappedBundle, entitledGroups: [resigned, unrelated], expected: resigned)
check(remappedBundle, entitledGroups: [unrelated], expected: nil)

let custom = "group.com.example.shared"
let configuredBundle = try makeBundle("com.example.keytao", metadata: ["KeyTaoAppGroupIdentifier": custom])
check(configuredBundle, entitledGroups: [official, custom], expected: custom)
check(configuredBundle, entitledGroups: [official], expected: nil)

print("iOS App Group resolution checks passed")
