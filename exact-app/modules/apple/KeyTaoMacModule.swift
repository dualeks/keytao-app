#if os(macOS)
import AppKit
import Foundation

/// macOS app-owned Exact module that tints the native Liquid Glass sidebar's
/// SF Symbol icons to follow KeyTao's active theme accent color.
final class KeyTaoMacModule: ExactModule {
    private weak var window: NSWindow?
    private weak var sidebarTable: NSTableView?
    private var accentColor: NSColor?
    private var accentHex: String = ""
    private var observers: [NSObjectProtocol] = []
    private let trace = ProcessInfo.processInfo.environment["EXACT_NATIVE_TRACE"] == "1"

    override func app(_ app: ExactApp) {
        if let hex = app.data[.accent], let parsed = Self.parseHexColor(hex) {
            accentColor = parsed
            accentHex = hex
        }
        if window == nil, let candidate = app.application?.windows.first(where: { $0.isVisible }) ?? app.application?.mainWindow {
            attachWindow(candidate)
        }
        scheduleTintPass()
    }

    override func appEnded(_ app: ExactApp) {
        clearObservers()
        window = nil
        sidebarTable = nil
    }

    override func window(_ exactWindow: ExactWindow) {
        if let nsWindow = exactWindow.window {
            attachWindow(nsWindow)
        }
        scheduleTintPass()
    }

    override func windowEnded(_ exactWindow: ExactWindow) {
        clearObservers()
        window = nil
        sidebarTable = nil
    }

    override func destroy() {
        clearObservers()
        window = nil
        sidebarTable = nil
    }

    private func attachWindow(_ nsWindow: NSWindow) {
        if window === nsWindow, !observers.isEmpty {
            return
        }
        clearObservers()
        window = nsWindow
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: nsWindow,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleTintPass()
            }
        )
        observers.append(
            center.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: nsWindow,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleTintPass()
            }
        )
        observers.append(
            center.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.scheduleTintPass()
            }
        )
        observers.append(
            center.addObserver(
                forName: NSTableView.selectionDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let self, let table = note.object as? NSTableView else { return }
                if table === self.sidebarTable || table.window === self.window {
                    self.scheduleTintPass()
                }
            }
        )
    }

    private func clearObservers() {
        let center = NotificationCenter.default
        for token in observers {
            center.removeObserver(token)
        }
        observers.removeAll()
    }

    private func scheduleTintPass() {
        applySidebarAccent()
        DispatchQueue.main.async { [weak self] in
            self?.applySidebarAccent()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.applySidebarAccent()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
            self?.applySidebarAccent()
        }
    }

    private func applySidebarAccent() {
        guard let accent = accentColor else { return }
        if sidebarTable == nil || sidebarTable?.window == nil {
            sidebarTable = findSidebarTable()
        }
        guard let table = sidebarTable else {
            if trace {
                fputs("keytao-mac-module: sidebar table not found yet (accent=\(accentHex))\n", stderr)
            }
            return
        }
        let selectedRow = table.selectedRow
        let windowIsKey = table.window?.isKeyWindow ?? true
        let rowCount = table.numberOfRows
        guard rowCount > 0 else { return }

        var tintedCount = 0
        for row in 0..<rowCount {
            guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView,
                  let imageView = cell.imageView else {
                continue
            }
            let emphasized = cell.backgroundStyle == .emphasized || (row == selectedRow && windowIsKey)
            let desired: NSColor = emphasized ? .white : accent
            // Set both contentTintColor and SF Symbol paletteColors so AppKit's
            // .sourceList table never falls back to macOS system blue.
            imageView.contentTintColor = desired
            if #available(macOS 12.0, *) {
                imageView.symbolConfiguration = NSImage.SymbolConfiguration(paletteColors: [desired])
            }
            tintedCount += 1
        }
        if trace {
            fputs("keytao-mac-module: tinted \(tintedCount)/\(rowCount) sidebar icons with \(accentHex) (selected=\(selectedRow), key=\(windowIsKey))\n", stderr)
        }
    }

    private func findSidebarTable() -> NSTableView? {
        let windows: [NSWindow] = [window, NSApp?.mainWindow, NSApp?.keyWindow]
            .compactMap { $0 } + (NSApp?.windows ?? [])
        var seen = Set<ObjectIdentifier>()
        for candidate in windows {
            let id = ObjectIdentifier(candidate)
            if !seen.insert(id).inserted { continue }
            if let root = candidate.contentView, let table = findSourceListTable(in: root) {
                return table
            }
        }
        return nil
    }

    private func findSourceListTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView, table.style == .sourceList {
            return table
        }
        for subview in view.subviews {
            if let found = findSourceListTable(in: subview) {
                return found
            }
        }
        return nil
    }

    private static func parseHexColor(_ raw: String) -> NSColor? {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else {
            return nil
        }
        let r, g, b, a: CGFloat
        if hex.count == 6 {
            r = CGFloat((value >> 16) & 0xFF) / 255.0
            g = CGFloat((value >> 8) & 0xFF) / 255.0
            b = CGFloat(value & 0xFF) / 255.0
            a = 1.0
        } else {
            r = CGFloat((value >> 24) & 0xFF) / 255.0
            g = CGFloat((value >> 16) & 0xFF) / 255.0
            b = CGFloat((value >> 8) & 0xFF) / 255.0
            a = CGFloat(value & 0xFF) / 255.0
        }
        return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

let exactModule: ExactModule.Type = KeyTaoMacModule.self
#else
final class KeyTaoMacModule: ExactModule {}
let exactModule: ExactModule.Type = KeyTaoMacModule.self
#endif
