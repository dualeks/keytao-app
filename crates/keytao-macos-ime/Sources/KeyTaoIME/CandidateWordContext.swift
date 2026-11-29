import Cocoa
import CKeytaoCore

struct CandidateWordContext: Codable {
    var action: String
    let packageKey: String?
    let schema: String
    let code: String
    let word: String

    static func read(session: UnsafeMutableRawPointer, row: KeyTaoPanelCandidate, schema: String) -> Self? {
        guard row.index >= 0,
              let json = keytao_session_candidate_word_action_json(session, UInt(row.index)) else { return nil }
        defer { keytao_free_string(json) }
        let data = Data(String(cString: json).utf8)
        guard let context = try? JSONDecoder().decode(Self.self, from: data),
              context.schema == schema, context.word == row.text else { return nil }
        return context
    }

    func menu(target: AnyObject, action: Selector) -> NSMenu? {
        guard !schema.isEmpty, !code.isEmpty, !word.isEmpty else { return nil }
        let menu = NSMenu()
        var actions = [("修改词条", "edit_code_order"), ("插入词条", "insert_code_word")]
        if let packageKey, !packageKey.isEmpty {
            actions += [("置顶", "pin_candidate"), ("隐藏", "hide_candidate")]
        }
        for (title, name) in actions {
            var request = self
            request.action = name
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = target
            item.representedObject = request
        }
        return menu
    }

    func open() {
        guard let data = try? JSONEncoder().encode(self),
              let json = String(data: data, encoding: .utf8),
              keytao_stage_candidate_word_action(json),
              let url = URL(string: "keytao://ime/quick-add") else {
            NSSound.beep()
            return
        }
        KeyTaoRuntime.openAppAction(url)
    }
}
