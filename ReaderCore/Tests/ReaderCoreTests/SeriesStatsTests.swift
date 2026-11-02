import Testing
@testable import ReaderCore

@Suite struct SeriesStatsTests {
    /// Named apart from the `stats` locals below, which would hide it from the rest of their test.
    private func make(_ pairs: [(String, String)]) -> SeriesStats {
        SeriesStats(pairs.map { SeriesDescription.Stat(label: $0.0, value: $0.1) })
    }

    @Test func asuraScansLineGoesToTheHeader() {
        let parsed = SeriesDescription.parse("Rank: #3 • Rating: 9.91 • Bookmarks: 117.8K\n\nA hero rises.")
        let stats = SeriesStats(parsed.stats)
        #expect(stats.rank == "#3")
        #expect(stats.followers == "117.8K")
        #expect(stats.rating?.text == "9.91")
        #expect(abs((stats.rating?.stars ?? 0) - 4.955) < 0.0001)
        #expect(stats.other.isEmpty)
        #expect(!stats.isEmpty)
    }

    @Test func ratingScales() {
        let cases: [(String, Double)] = [
            ("9.91", 4.955), ("8.5", 4.25), ("4.5", 4.5), ("5", 5), ("0", 0), ("92%", 4.6), ("85", 4.25),
            ("4.5/5", 4.5), ("8.7 / 10", 4.35), ("7/10 (1.2K votes)", 3.5), ("9,1", 4.55), ("15/10", 5),
        ]
        for (value, stars) in cases {
            let found = SeriesStats.stars(value)
            #expect(found != nil && abs(found! - stars) < 0.0001, "\(value): \(String(describing: found))")
        }
        for value in ["N/A", "Not rated", "250", "3/0"] { #expect(SeriesStats.stars(value) == nil, "\(value)") }
    }

    @Test func labelsAreMatchedLoosely() {
        let stats = make([("Score", "4.2"), ("Ranking", "12"), ("Followers", "3K"), ("Total Views", "1.2M")])
        #expect(abs((stats.rating?.stars ?? 0) - 4.2) < 0.0001)
        // A bare number is a rank all the same.
        #expect(stats.rank == "#12")
        #expect(stats.followers == "3K")
        #expect(stats.views == "1.2M")
        #expect(stats.other.isEmpty)
    }

    @Test func whatTheHeaderCannotShowStaysInTheDescription() {
        let stats = make([("Rating", "N/A"), ("Status", "Ongoing"), ("Rank", "N/A"), ("Rank", "#1"), ("Rank", "#2"), ("Rating", "8")])
        #expect(stats.rank == "#1")
        #expect(stats.rating?.text == "8")
        #expect(stats.other == [
            .init(label: "Rating", value: "N/A"), .init(label: "Status", value: "Ongoing"),
            .init(label: "Rank", value: "N/A"), .init(label: "Rank", value: "#2"),
        ])
        #expect(SeriesStats([.init(label: "Rank", value: "#1,204")]).rank == "#1,204")
        #expect(SeriesStats([.init(label: "Rank", value: "#")]).rank == nil)
        let unnumbered = make([("Bookmarks", "N/A"), ("Views", "none"), ("Bookmarks", "2.1K")])
        #expect(unnumbered.followers == "2.1K")
        #expect(unnumbered.views == nil)
        #expect(unnumbered.other == [.init(label: "Bookmarks", value: "N/A"), .init(label: "Views", value: "none")])
    }

    @Test func noStatsIsEmpty() {
        #expect(SeriesStats([]).isEmpty)
        #expect(make([("Status", "Ongoing"), ("Type", "Manhwa")]).isEmpty)
    }
}

@Suite struct CoverBackdropTests {
    @Test func sampleHeightFollowsTheCover() {
        #expect(CoverBackdrop.sampleHeight(width: 400, height: 600) == 96)
        #expect(CoverBackdrop.sampleHeight(width: 600, height: 400) == 43)
        #expect(CoverBackdrop.sampleHeight(width: 100, height: 10_000) == CoverBackdrop.maxSampleHeight)
        #expect(CoverBackdrop.sampleHeight(width: 0, height: 10) == CoverBackdrop.sampleWidth)
    }

    @Test func flatColourStaysFlat() {
        let pixel: [UInt8] = [200, 100, 50, 255]
        let flat = Array([[UInt8]](repeating: pixel, count: 8 * 5).joined())
        #expect(CoverBackdrop.blurred(rgba: flat, width: 8, height: 5) == flat)
    }

    @Test func aSharpEdgeIsSoftened() {
        // Left half black, right half white, 12 by 3.
        let width = 12, height = 3
        var rgba: [UInt8] = []
        for _ in 0..<height { for x in 0..<width { rgba += x < width / 2 ? [0, 0, 0, 255] : [255, 255, 255, 255] } }
        let blurred = CoverBackdrop.blurred(rgba: rgba, width: width, height: height)
        let row = (0..<width).map { blurred[($0 + width) * 4] }
        // The ends stay near their colour, the middle steps through grey, and the row only ever gets lighter.
        #expect(row.first! < 16)
        #expect(row.last! > 239)
        #expect(row[width / 2 - 1] > 0 && row[width / 2 - 1] < 128)
        #expect(row[width / 2] > 128 && row[width / 2] < 255)
        #expect(row == row.sorted())
        // Alpha stays opaque, and every row reads the same: nothing bleeds in from the top or bottom edge.
        #expect((0..<(width * height)).allSatisfy { blurred[$0 * 4 + 3] == 255 })
        #expect(Array(blurred[0..<(width * 4)]) == Array(blurred[(width * 8)..<(width * 12)]))
    }

    @Test func badInputComesBackUnchanged() {
        let short: [UInt8] = [1, 2, 3]
        #expect(CoverBackdrop.blurred(rgba: short, width: 2, height: 2) == short)
    }
}
