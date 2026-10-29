import Testing
@testable import ReaderCore

@Suite struct AlternativeTitlesTests {
    static let overgeared = "템빨 • Overgeared • Grid's Item Peak • Item Overgeared • Over Geared • Over Power • Temppal • テムパル • 装备之神 • Во всеоружии • مجهز بالكامل • Trâm Anh Thế Phiệt • Suréquipé • Equipado Hasta Los Dientes • O Super Equipado • Terlalu Banyak Diperlengkapi"

    @Test func bulletListAfterHeadingInline() {
        let parsed = SeriesDescription.parse("  Story one.\n\n  Alternative Titles:\n  A • B • C")
        #expect(parsed.summary == "Story one.")
        #expect(parsed.alternativeTitles == ["A", "B", "C"])
    }

    @Test func newlineList() {
        let parsed = SeriesDescription.parse("Story.\n\nAlternative Titles\nOne\nTwo\n\nMore story.")
        #expect(parsed.alternativeTitles == ["One", "Two"])
        #expect(parsed.summary == "Story.\n\nMore story.")
    }

    @Test func commaListAfterAlsoKnownAs() {
        let parsed = SeriesDescription.parse("Story. Also Known As: One, Two, one")
        // Inline in prose is not a heading; only a line that starts with one is.
        #expect(parsed.alternativeTitles.isEmpty)
        let line = SeriesDescription.parse("Story.\nAlso Known As: One, Two, one")
        #expect(line.alternativeTitles == ["One", "Two"])
        #expect(line.summary == "Story.")
    }

    @Test func slashAndOtherSeparators() {
        #expect(SeriesDescription.parse("AKA: A / B; C | D").alternativeTitles == ["A", "B", "C", "D"])
    }

    @Test func mainTitleAndExtrasAreHandled() {
        let parsed = SeriesDescription.parse("Alt Titles: Main • B", title: "main", extraTitles: ["Komga One"])
        #expect(parsed.alternativeTitles == ["Komga One", "B"])
    }

    @Test func storyRightAfterHeadingStaysProse() {
        let parsed = SeriesDescription.parse("Alternative Titles:\nA, B\nThe hero finds a sword, and every swing makes him stronger.\nMore story.")
        #expect(parsed.alternativeTitles == ["A", "B"])
        #expect(parsed.summary == "The hero finds a sword, and every swing makes him stronger.\nMore story.")
    }

    @Test func proseStartingWithAlternativeStays() {
        let text = "Alternative history of a war."
        #expect(SeriesDescription.parse(text).summary == text)
    }

    @Test func blankLinesCollapseAndIndentGoes() {
        let parsed = SeriesDescription.parse("   One.\n\n\n\n     Two.\n")
        #expect(parsed.summary == "One.\n\nTwo.")
    }

    @Test func languageTags() {
        let tags = Self.overgeared.components(separatedBy: " • ").map(TitleLanguage.tag)
        #expect(tags[0] == "ko")
        #expect(tags[1...6].allSatisfy { $0 == "en" })
        #expect(Array(tags[7...11]) == ["ja", "zh", "ru", "ar", "vi"])
        #expect(tags[12...].allSatisfy { $0 != "en" })
        #expect(TitleLanguage.tag("1234") == "en")
    }

    @Test func splitByLanguage() {
        let titles = Self.overgeared.components(separatedBy: " • ")
        let english = TitlePreferences(languages: ["en"]).split(titles, sourceLanguage: "en")
        #expect(english.shown == ["Overgeared", "Grid's Item Peak", "Item Overgeared", "Over Geared", "Over Power", "Temppal"])
        #expect(english.hidden.count == titles.count - 6)
        let both = TitlePreferences(languages: ["en", "ko"]).split(titles, sourceLanguage: "ko")
        #expect(both.shown.first == "템빨")
        #expect(both.shown.count == 7)
    }

    @Test func hideOriginalLanguage() {
        let prefs = TitlePreferences(languages: ["en", "ko"], hideOriginalLanguage: true)
        let result = prefs.split(["템빨", "Overgeared"], sourceLanguage: "ko")
        #expect(result.shown == ["Overgeared"])
        #expect(result.hidden == ["템빨"])
        // Sources send region codes, and "all" means no original language.
        #expect(prefs.split(["템빨", "Overgeared"], sourceLanguage: "ko-KR").hidden == ["템빨"])
        #expect(prefs.split(["템빨", "Overgeared"], sourceLanguage: "all").hidden.isEmpty)
    }

    @Test func storedPreferences() {
        #expect(TitlePreferences(stored: "en,ko").languages == ["en", "ko"])
        #expect(TitlePreferences(stored: "").languages == TitlePreferences.defaultLanguages)
    }

    @Test func searchMatchesHiddenTitles() {
        #expect(TitlePreferences.matches("템빨", title: "Overgeared", alternativeTitles: ["템빨"]))
        #expect(!TitlePreferences.matches("zzz", title: "Overgeared", alternativeTitles: ["템빨"]))
    }
}
