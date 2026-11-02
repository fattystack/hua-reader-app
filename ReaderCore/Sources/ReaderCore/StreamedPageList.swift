import Foundation

/// Compares a streamed chapter's saved page list with a fresh one. Streamed pages are kept by their index, so a list
/// that now holds other pages must not reuse them; a list whose image links only got new tokens still can.
public enum StreamedPageList {
    /// A page as the comparison sees it: the source's page address and its image link.
    public struct Page: Equatable, Sendable {
        public var page: String
        public var image: String

        public init(page: String, image: String) {
            self.page = page
            self.image = image
        }
    }

    /// The link without its query and fragment, where signed image links keep the token that expires.
    public static func stableLink(_ link: String) -> String {
        let cut = link.firstIndex { $0 == "?" || $0 == "#" } ?? link.endIndex
        return String(link[..<cut])
    }

    /// True when both lists hold the same pages in the same order, whatever their links' tokens.
    public static func samePages(_ saved: [Page], _ fresh: [Page]) -> Bool {
        saved.count == fresh.count && zip(saved, fresh).allSatisfy { old, new in
            stableLink(old.page) == stableLink(new.page) && stableLink(old.image) == stableLink(new.image)
        }
    }
}
