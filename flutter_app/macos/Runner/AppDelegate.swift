import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  let quickAdd = QuickAddPanelHost()

  static func main() {
    let commands = ["--deploy", "--reload", "--disable-engine", "--enable-engine"]
    guard CommandLine.arguments.dropFirst().contains(where: commands.contains) else {
      _ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
      return
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    let engine = FlutterEngine(name: "KeyTao command", project: nil)
    guard engine.run(withEntrypoint: nil) else { exit(EXIT_FAILURE) }
    withExtendedLifetime(engine) { app.run() }
    exit(EXIT_FAILURE)
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    !quickAdd.isOpen && (mainFlutterWindow as? MainFlutterWindow)?.isOpen != true
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    if quickAdd.busy { return .terminateCancel }
    if mainFlutterWindow?.contentViewController == nil { return .terminateNow }
    return super.applicationShouldTerminate(sender)
  }

  func quickAddWindowDidClose() {
    if !quickAdd.isOpen && (mainFlutterWindow as? MainFlutterWindow)?.isOpen != true {
      NSApp.terminate(nil)
    }
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }

  override func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
    (mainFlutterWindow as? MainFlutterWindow)?.showMain()
    return true
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    (mainFlutterWindow as? MainFlutterWindow)?.showMain()
    return false
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls {
      if url.scheme?.lowercased() == "keytao", url.host?.lowercased() == "ime" {
        switch url.path {
        case "/quick-add":
          quickAdd.open(["pending": true])
          continue
        case "/add-word", "/edit-code-order", "/insert-code-word":
          quickAdd.open(["url": url.absoluteString])
          continue
        default: break
        }
      }
      (mainFlutterWindow as? MainFlutterWindow)?.showMain(url: url.absoluteString)
    }
  }
}
