#if DEBUG
import SwiftUI
import WebKit

/// `-UITestWebCheckFixture`: a hidden row in More opens the check sheet on a fake challenge page at https://webcheck.test
/// that sets `cf_clearance` through `document.cookie` after a short delay. A label shows whether the cookie landed.
enum WebCheckFixture {
    static var enabled: Bool { ProcessInfo.processInfo.arguments.contains("-UITestWebCheckFixture") }
    static let packageID = "webcheck-fixture"
    static let url = URL(string: "https://webcheck.test/")!
    static let page = """
    <html><head><meta name="viewport" content="width=device-width"><title>Just a moment...</title></head>
    <body style="font-family:-apple-system;text-align:center;padding-top:30vh"><h2>Just a moment...</h2><p id="s">Checking your browser</p>
    <script>setTimeout(function(){document.cookie="cf_clearance=fixture; path=/";document.getElementById("s").textContent="Passed"},2500)</script></body></html>
    """
}

struct WebCheckFixtureRow: View {
    @State private var showing = false
    @State private var landed = false

    var body: some View {
        Section {
            Button("Web check fixture") {
                landed = false
                let jar = WebCheck.jar(for: WebCheckFixture.packageID)
                jar.cookies(for: WebCheckFixture.url)?.forEach(jar.deleteCookie)
                showing = true
            }
            .sheet(isPresented: $showing) {
                WebCheckView(
                    url: WebCheckFixture.url, packageID: WebCheckFixture.packageID, html: WebCheckFixture.page,
                    storage: WebCheck.jar(for: WebCheckFixture.packageID)
                ) { _ in
                    let jar = WebCheck.jar(for: WebCheckFixture.packageID)
                    landed = jar.cookies(for: WebCheckFixture.url)?.contains { $0.name == "cf_clearance" } == true
                }
            }
            Text(landed ? "cookie: yes" : "cookie: no").accessibilityIdentifier("webcheck-cookie")
        }
    }
}
#endif
