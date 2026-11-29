import Cocoa
import CKeytaoCore

struct CandidateWordContext: Decodable {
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
        for (title, path) in [("修改词条", "/edit-code-order"), ("插入词条", "/insert-code-word")] {
            var parts = URLComponents()
            parts.scheme = "keytao"
            parts.host = "ime"
            parts.path = path
            var query = [
                URLQueryItem(name: "schema", value: schema),
                URLQueryItem(name: "code", value: code),
                URLQueryItem(name: "word", value: word),
            ]
            if let packageKey, !packageKey.isEmpty {
                query.append(URLQueryItem(name: "packageKey", value: packageKey))
            }
            parts.queryItems = query
            // Dart decodes a literal plus in a query as a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            guard let url = parts.url else { return nil }
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = target
            item.representedObject = url
        }
        return menu
    }
}
