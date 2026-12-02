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

func check(
    _ bundle: Bundle,
    entitledGroups: Set<String>,
    signedGroups: [String]? = nil,
    peerGroups: [String]? = nil,
    hasUserRoot: (URL) -> Bool = { _ in false },
    expected: String?
) {
    let resolved = KeyTaoIOSAppGroup.resolve(
        bundle: bundle, signedGroups: signedGroups, peerGroups: peerGroups, hasUserRoot: hasUserRoot
    ) { identifier in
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
let seller = "group.seller.x"
let configuredBundle = try makeBundle("com.example.keytao", metadata: ["KeyTaoAppGroupIdentifier": custom])
check(configuredBundle, entitledGroups: [official, custom], expected: custom)
check(configuredBundle, entitledGroups: [official, seller], signedGroups: [seller], expected: nil)

let selfSignedBundle = try makeBundle("com.example.keytao")
check(selfSignedBundle, entitledGroups: [official, seller], signedGroups: [seller], expected: official)
check(selfSignedBundle, entitledGroups: [seller], signedGroups: [seller], peerGroups: [seller], expected: seller)
check(
    selfSignedBundle, entitledGroups: ["group.a", "group.z"], signedGroups: ["group.a", "group.z"],
    peerGroups: ["group.z"], expected: "group.z"
)
check(
    selfSignedBundle, entitledGroups: ["group.a", "group.b"], signedGroups: ["group.b", "group.a"],
    expected: "group.a"
)
check(
    selfSignedBundle, entitledGroups: ["group.a", "group.b"], signedGroups: ["group.a", "group.b"],
    hasUserRoot: { $0.lastPathComponent == "group.b" }, expected: "group.b"
)
check(selfSignedBundle, entitledGroups: ["group.a"], signedGroups: ["group.a"], peerGroups: ["group.z"], expected: nil)

print("iOS App Group resolution checks passed")

func checkSignedGroups(_ path: String, expected: [String]?) {
    let executable = URL(fileURLWithPath: path)
    let groups = KeyTaoIOSAppGroup.signedGroups(executable: executable)
    guard groups == expected else {
        let details = "expected \(String(describing: expected)), got \(String(describing: groups))"
        fputs("ERROR: \(executable.lastPathComponent): \(details)\n", stderr)
        exit(EXIT_FAILURE)
    }
}

if CommandLine.arguments.count > 1 {
    precondition(CommandLine.arguments.count == 4)
    checkSignedGroups(CommandLine.arguments[1], expected: ["group.test.one", "group.test.two"])
    checkSignedGroups(CommandLine.arguments[2], expected: [])
    checkSignedGroups(CommandLine.arguments[3], expected: nil)
    print("iOS App Group signature checks passed")
}
