import Testing
@testable import ReaderCore

@Suite struct StreamedPageListTests {
    private func list(_ images: [String], pages: [String]? = nil) -> [StreamedPageList.Page] {
        images.enumerated().map { index, image in StreamedPageList.Page(page: pages?[index] ?? "", image: image) }
    }

    @Test func newTokensAreTheSamePages() {
        let saved = list(["https://cdn.test/c1/001.jpg?token=old&exp=1", "https://cdn.test/c1/002.jpg?token=old&exp=1"])
        let fresh = list(["https://cdn.test/c1/001.jpg?token=new&exp=2", "https://cdn.test/c1/002.jpg?token=new&exp=2"])
        #expect(StreamedPageList.samePages(saved, fresh))
    }

    @Test func anotherPageCountIsAnotherChapter() {
        let saved = list(["https://cdn.test/c1/001.jpg", "https://cdn.test/c1/002.jpg"])
        let fresh = list(["https://cdn.test/c1/001.jpg"])
        #expect(!StreamedPageList.samePages(saved, fresh))
    }

    @Test func otherImagesAreAnotherChapter() {
        let saved = list(["https://cdn.test/c1/001.jpg", "https://cdn.test/c1/002.jpg"])
        let fresh = list(["https://cdn.test/c1-v2/001.jpg", "https://cdn.test/c1-v2/002.jpg"])
        #expect(!StreamedPageList.samePages(saved, fresh))
    }

    @Test func pageAddressesCountToo() {
        let saved = list(["", ""], pages: ["/c/1/p1", "/c/1/p2"])
        #expect(StreamedPageList.samePages(saved, list(["", ""], pages: ["/c/1/p1", "/c/1/p2"])))
        #expect(!StreamedPageList.samePages(saved, list(["", ""], pages: ["/c/1/p2", "/c/1/p1"])))
    }

    @Test func stableLinkCutsQueryAndFragment() {
        #expect(StreamedPageList.stableLink("https://a.test/x.jpg?sig=1#frag") == "https://a.test/x.jpg")
        #expect(StreamedPageList.stableLink("https://a.test/x.jpg#frag") == "https://a.test/x.jpg")
        #expect(StreamedPageList.stableLink("https://a.test/x.jpg") == "https://a.test/x.jpg")
        #expect(StreamedPageList.stableLink("") == "")
    }

    @Test func emptyListsMatch() {
        #expect(StreamedPageList.samePages([], []))
    }
}
