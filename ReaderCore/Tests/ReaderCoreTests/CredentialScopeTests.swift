import Foundation
import Testing
@testable import ReaderCore

@Suite struct CredentialScopeTests {
    let server = URL(string: "https://lib.example.com/opds")!

    private func allowed(_ s: String, server: URL? = nil) -> Bool {
        shouldSendCredentials(server: server ?? self.server, to: URL(string: s)!)
    }

    @Test func sameOrigin() {
        #expect(allowed("https://lib.example.com/opds/page?n=2"))
        #expect(allowed("https://LIB.example.com:443/x"))
    }

    @Test func otherHostOrPort() {
        #expect(!allowed("https://evil.example.org/x"))
        #expect(!allowed("https://lib.example.com.evil.org/x"))
        #expect(!allowed("https://lib.example.com:8443/x"))
    }

    @Test func downgradeAndNonHTTP() {
        #expect(!allowed("http://lib.example.com/x"))
        #expect(!allowed("ftp://lib.example.com/x"))
        #expect(allowed("http://nas.local:8080/a", server: URL(string: "http://nas.local:8080/opds")!))
    }
}
