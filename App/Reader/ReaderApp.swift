import SwiftData
import SwiftUI

@main
struct ReaderApp: App {
    private let container: ModelContainer
    @State private var pro = ProStore()

    init() {
        container = Self.makeContainer()
        #if DEBUG
        UITestSeed.applyIfRequested(to: container)
        OPDSFixture.applyIfRequested(to: container)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environment(pro)
        }
        .modelContainer(container)
    }

    private static func makeContainer() -> ModelContainer {
        do {
            return try ModelContainer(for: ComicRecord.self, CategoryRecord.self, ServerRecord.self)
        } catch {
            do {
                return try ModelContainer(
                    for: ComicRecord.self,
                    CategoryRecord.self,
                    ServerRecord.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)
                )
            } catch {
                preconditionFailure("Unable to open the library store.")
            }
        }
    }
}
