import Foundation

final class KeyTaoIOSCloudPredictionClient: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = KeyTaoIOSCloudPredictionClient()

    private struct Auth: Decodable, Equatable {
        let auth_token: String
        let api_base: String
    }

    private struct Item: Codable {
        let text: String
        let kind: Kind
        let replace: String?
        let deleteChars: Int?
        let commitText: String?

        enum Kind: String, Codable {
            case word, phrase, sentence, emoji, correction
        }
    }

    private struct Response: Decodable {
        let items: [Item]
    }

    private final class Flight {
        let task: URLSessionDataTask
        let finished = DispatchSemaphore(value: 0)
        var data = Data()
        var succeeded = false

        init(task: URLSessionDataTask) { self.task = task }
    }

    private let lock = NSLock()
    private var generation: UInt = 0
    private var authFile: URL?
    private var cachedAuth: (modified: Date, inode: UInt64, auth: Auth)?
    private var session: URLSession?
    private var flight: Flight?

    // Called on the main thread before installing or clearing the C provider.
    func configure(authFile: URL?) -> UInt? {
        lock.lock()
        defer { lock.unlock() }
        guard self.authFile != authFile else { return nil }
        generation &+= 1
        self.authFile = authFile
        cachedAuth = nil
        session?.invalidateAndCancel()
        session = nil
        flight?.finished.signal()
        flight = nil
        return generation
    }

    // The Rust prediction worker is the only caller that waits for networking.
    func predict(_ body: Data, generation: UInt) -> UnsafeMutablePointer<CChar>? {
        guard let (pending, auth) = start(body, generation: generation) else { return nil }
        let completed = pending.finished.wait(timeout: .now() + 3) == .success
        lock.lock()
        let data: Data?
        if flight === pending {
            data = completed && pending.succeeded && readAuth() == auth ? pending.data : nil
            flight = nil
        } else {
            data = nil
        }
        lock.unlock()
        if !completed { pending.task.cancel() }
        guard let data, let response = try? JSONDecoder().decode(Response.self, from: data),
              !response.items.isEmpty, let encoded = try? JSONEncoder().encode(response.items) else { return nil }
        return strdup(String(decoding: encoded, as: UTF8.self))
    }

    private func start(_ body: Data, generation: UInt) -> (Flight, Auth)? {
        lock.lock()
        defer { lock.unlock() }
        guard generation == self.generation, flight == nil, let auth = readAuth(), !auth.auth_token.isEmpty,
              let base = URL(string: auth.api_base), let host = base.host,
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil,
              base.scheme == "https" || (base.scheme == "http" && ["localhost", "127.0.0.1"].contains(host))
        else { return nil }

        let session = self.session ?? makeSession()
        self.session = session
        var request = URLRequest(url: base.appendingPathComponent("api/ai/predict"))
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(auth.auth_token)", forHTTPHeaderField: "Authorization")
        let pending = Flight(task: session.dataTask(with: request))
        flight = pending
        pending.task.resume()
        return (pending, auth)
    }

    private func readAuth() -> Auth? {
        guard let authFile,
              let attributes = try? FileManager.default.attributesOfItem(atPath: authFile.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let modified = attributes[.modificationDate] as? Date,
              let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let size = (attributes[.size] as? NSNumber)?.intValue, size <= 8192
        else {
            cachedAuth = nil
            return nil
        }
        if let cachedAuth, cachedAuth.modified == modified, cachedAuth.inode == inode {
            return cachedAuth.auth
        }
        cachedAuth = nil
        guard let data = try? Data(contentsOf: authFile),
              let auth = try? JSONDecoder().decode(Auth.self, from: data) else { return nil }
        cachedAuth = (modified, inode, auth)
        return auth
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 3
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let ok = (response as? HTTPURLResponse)?.statusCode == 200
            && response.expectedContentLength <= 64 * 1024
        completionHandler(ok ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard let flight, flight.task === dataTask else { return }
        guard data.count <= 64 * 1024 - flight.data.count else {
            dataTask.cancel()
            return
        }
        flight.data.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        defer { lock.unlock() }
        guard let flight, flight.task === task else { return }
        flight.succeeded = error == nil
        flight.finished.signal()
    }
}
