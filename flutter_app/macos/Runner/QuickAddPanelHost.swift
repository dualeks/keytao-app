import Cocoa
import FlutterMacOS

final class QuickAddPanelHost: NSObject, NSWindowDelegate {
  static let channelName = "ink.rea.keytao/quick-add"
  private var panel: NSPanel?
  private var engine: FlutterEngine?
  private var channel: FlutterMethodChannel?
  private var completion: FlutterResult?
  private(set) var busy = false
  private var saved = false
  var isOpen: Bool { panel != nil }

  func open(_ request: [String: Any], completion: FlutterResult? = nil) {
    if let panel {
      panel.makeKeyAndOrderFront(nil)
      completion?(nil)
      return
    }
    let engine = FlutterEngine(name: "KeyTao quick add", project: nil)
    let controller = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
    guard engine.run(withEntrypoint: "quickAddMain") else {
      completion?(FlutterError(code: "QUICK_ADD_START", message: "无法打开快捷加词窗口", details: nil))
      return
    }
    let channel = FlutterMethodChannel(name: Self.channelName, binaryMessenger: engine.binaryMessenger)
    var pending: [String: Any]? = request
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(nil); return }
      switch call.method {
      case "takeRequest":
        result(pending)
        pending = nil
      case "setBusy":
        busy = call.arguments as? Bool == true
        self.panel?.standardWindowButton(.closeButton)?.isEnabled = !busy
        result(nil)
      case "close":
        saved = call.arguments as? Bool == true
        result(nil)
        DispatchQueue.main.async { [weak panel = self.panel] in panel?.close() }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let panel = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
      styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
      backing: .buffered, defer: true)
    panel.contentMinSize = NSSize(width: 370, height: 340)
    panel.title = "快捷添加自造词"
    panel.isReleasedWhenClosed = false
    panel.isFloatingPanel = true
    panel.animationBehavior = .none
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.canHide = false
    panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    panel.delegate = self
    self.engine = engine
    self.channel = channel
    self.completion = completion
    self.panel = panel
    panel.contentViewController = controller
    panel.setContentSize(NSSize(width: 520, height: 460))
    panel.center()
    panel.makeKeyAndOrderFront(nil)
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool { !busy }

  func windowWillClose(_ notification: Notification) {
    guard let panel, notification.object as? NSPanel === panel else { return }
    let finish = completion
    let didSave = saved
    completion = nil
    busy = false
    saved = false
    channel?.setMethodCallHandler(nil)
    channel = nil
    panel.delegate = nil
    self.panel = nil
    let closedEngine = engine
    engine = nil
    panel.orderOut(nil)
    DispatchQueue.main.async {
      panel.contentViewController = nil
      closedEngine?.shutDownEngine()
      (NSApp.delegate as? AppDelegate)?.quickAddWindowDidClose()
    }
    finish?(didSave)
  }
}
