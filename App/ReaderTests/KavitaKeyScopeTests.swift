import Foundation
import Testing
@testable import Reader

/// A saved Kavita link gets the server's key back only when it points at that server: saved links can come from a backup.
@MainActor @Suite struct KavitaKeyScopeTests {
    @Test func keyGoesOnlyToTheServersOwnAddress() throws {
        let server = ServerRecord(name: "Kavita", urlString: "https://kavita.test:5000", username: "", kind: .kavita)
        Keychain.setPassword("SECRET-KEY", for: server.id)
        defer { Keychain.setPassword("", for: server.id) }

        #expect(server.resolved("https://kavita.test:5000/api/opds/{apikey}/series/3")?.absoluteString == "https://kavita.test:5000/api/opds/SECRET-KEY/series/3")
        // Another host, another port, or a downgrade to http: no key, and no link.
        #expect(server.resolved("https://evil.example/x?k={apikey}") == nil)
        #expect(server.resolved("https://kavita.test:5001/api/opds/{apikey}") == nil)
        #expect(server.resolved("http://kavita.test:5000/api/opds/{apikey}") == nil)
        // A link without the key is left as it is.
        #expect(server.resolved("https://covers.example/a.jpg")?.absoluteString == "https://covers.example/a.jpg")
        #expect(server.resolved(nil) == nil)
    }
}
