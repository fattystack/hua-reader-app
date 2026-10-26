import SwiftData
import SwiftUI

@main
struct ReaderApp: App {
    private let container: ModelContainer

    init() {
        container = Self.makeContainer()
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
        }
        .modelContainer(container)
    }

    private static func makeContainer() -> ModelContainer {
        do {
            return try ModelContainer(for: ComicRecord.self, CategoryRecord.self)
        } catch {
            do {
                return try ModelContainer(
                    for: ComicRecord.self,
                    CategoryRecord.self,
                    configurations: ModelConfiguration(isStoredInMemoryOnly: true)
                )
            } catch {
                preconditionFailure("Unable to open the library store.")
            }
        }
    }
}
