import Foundation
import ReaderCore
import os
import Security
import SwiftData

@Model
final class ServerRecord {
    var id: UUID = UUID()
    var name: String = ""
    var urlString: String = ""
    var username: String = ""
    var createdAt: Date = Date.now
    /// "opds", "komga" or "kavita". The default keeps stores created before this field loadable.
    var kindRaw: String = "opds"

    init(name: String, urlString: String, username: String, kind: ServerKind = .opds) {
        self.kindRaw = kind.rawValue
        self.id = UUID()
        self.name = name
        self.urlString = urlString
        self.username = username
        self.createdAt = .now
    }

    var source: ServerSource {
        ServerSource(
            id: id, username: username, baseURL: URL(string: urlString),
            kavita: kind == .kavita ? URL(string: urlString).map(KavitaAPI.init) : nil
        )
    }
    var kind: ServerKind { ServerKind(rawValue: kindRaw) ?? .opds }
}

enum ServerKind: String, CaseIterable, Identifiable {
    case opds, komga, kavita
    var id: String { rawValue }
    var title: String {
        switch self {
        case .opds: "OPDS"
        case .komga: "Komga"
        case .kavita: "Kavita"
        }
    }
}

/// What a request needs to talk to a server. The password stays in the Keychain until a request is built.
/// For Kavita the Keychain holds the API key instead, and `kavita` is set.
struct ServerSource: Hashable, Sendable {
    var id: UUID
    var username: String
    var baseURL: URL?
    var kavita: KavitaAPI?
}

enum Keychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.fattystack.reader.server",
         kSecAttrAccount as String: account]
    }

    #if DEBUG
    private static let debugSecrets = OSAllocatedUnfairLock(initialState: [UUID: String]())
    #endif

    /// Secrets already read. A Keychain read is a call into another process (about a millisecond), and the Library
    /// and History resolve every Kavita series' server on each redraw. Only found secrets are kept, so a read that
    /// failed before first unlock is tried again.
    private static let cache = OSAllocatedUnfairLock(initialState: [UUID: String]())

    static func password(for id: UUID) -> String? {
        if let known = cache.withLock({ $0[id] }) { return known }
        let found = readPassword(for: id)
        if let found { cache.withLock { $0[id] = found } }
        return found
    }

    private static func readPassword(for id: UUID) -> String? {
        var request = query(id.uuidString)
        request[kSecReturnData as String] = true
        var result: AnyObject?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            #if DEBUG
            return debugSecrets.withLock { $0[id] }
            #else
            return nil
            #endif
        }
        return String(data: data, encoding: .utf8)
    }

    /// False when the Keychain refused the write.
    @discardableResult
    static func setPassword(_ password: String, for id: UUID) -> Bool {
        cache.withLock { $0[id] = nil }
        SecItemDelete(query(id.uuidString) as CFDictionary)
        #if DEBUG
        debugSecrets.withLock { $0[id] = nil }
        #endif
        guard !password.isEmpty else { return true }
        var item = query(id.uuidString)
        item[kSecValueData as String] = Data(password.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        #if DEBUG
        // UI tests run unsigned, where the Keychain refuses writes; keep the secret in memory for the session.
        if status != errSecSuccess { debugSecrets.withLock { $0[id] = password } }
        return true
        #else
        return status == errSecSuccess
        #endif
    }
}

enum ServerError: LocalizedError {
    case unauthorized
    case http(Int)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .unauthorized: "Wrong username or password."
        case .http(let code): "The server answered with error \(code)."
        case .network(let message): message
        }
    }
}

/// Plain authenticated GETs against a server. Shared by anything that talks to one.
enum ServerClient {
    static func request(_ url: URL, source: ServerSource) -> URLRequest {
        var request = URLRequest(url: url)
        if !source.username.isEmpty, let base = source.baseURL, shouldSendCredentials(server: base, to: url) {
            let login = "\(source.username):\(Keychain.password(for: source.id) ?? "")"
            request.setValue("Basic " + Data(login.utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        if http.statusCode == 401 { throw ServerError.unauthorized }
        if !(200..<300).contains(http.statusCode) { throw ServerError.http(http.statusCode) }
    }

    static func data(_ url: URL, source: ServerSource) async throws -> Data {
        do {
            let (data, response) = try await URLSession.shared.data(for: request(url, source: source))
            try check(response)
            return data
        } catch let error as ServerError {
            throw error
        } catch where LoadFailure.isCancellation(error) {
            throw error // not a network failure: callers tell it from one
        } catch {
            throw ServerError.network(error.localizedDescription)
        }
    }

    /// A request with a body (Komga read-progress PATCH).
    static func send(_ url: URL, method: String, body: Data, source: ServerSource) async throws {
        guard Privacy.recordsProgress else { return } // incognito
        var request = request(url, source: source)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            try check(response)
        } catch let error as ServerError {
            throw error
        } catch where LoadFailure.isCancellation(error) {
            throw error // not a network failure: callers tell it from one
        } catch {
            throw ServerError.network(error.localizedDescription)
        }
    }

    /// Downloads to a temporary file named `name`, ready for the importer.
    static func download(_ url: URL, source: ServerSource, name: String) async throws -> URL {
        do {
            let (file, response) = try await URLSession.shared.download(for: request(url, source: source))
            try check(response)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent(name)
            try FileManager.default.moveItem(at: file, to: destination)
            return destination
        } catch let error as ServerError {
            throw error
        } catch where LoadFailure.isCancellation(error) {
            throw error // not a network failure: callers tell it from one
        } catch {
            throw ServerError.network(error.localizedDescription)
        }
    }

    static func feed(_ url: URL, source: ServerSource) async throws -> OPDSFeed {
        let data = try await data(url, source: source)
        return try OPDSParser.parse(data, url: url)
    }
}
