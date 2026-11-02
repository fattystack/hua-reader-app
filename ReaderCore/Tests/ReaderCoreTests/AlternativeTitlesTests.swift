import Testing
@testable import ReaderCore

@Suite struct AlternativeTitlesTests {
    /// The Greatest Estate Developer as Asura Scans sends it: a stats line, the summary, then the translated titles.
    static let estateTitle = "The Greatest Estate Developer"
    static let estateStats = "Rank: #3 • Rating: 9.91 • Bookmarks: 117.8K"
    static let estateSummary = "When civil engineering student Suho Kim falls asleep reading a fantasy novel, he wakes up as a character in the book! Suho is now in the body of Lloyd Frontera, a lazy noble who loves to drink, and whose family is in a mountain of debt. Using his engineering knowledge, Suho designs inventions to avert the terrible future that lies in wait for him. With the help of a giant hamster, a knight, and the world’s magic, can Suho dig his new family out of debt and build a better future?"
    static let estateTitles = ["O Melhor Engenheiro Do Mundo", "Система всемогущего дизайнера", "ยอดสถาปนิกผู้พิทักษ์อาณาจักร", "The Greatest Estate Designer", "Bậc Thầy Thiết Kế Điền Trang", "史诗级领地设计师", "史上最高の領地設計士", "Loco Frontera", "역대급 영지 설계사", "Yeogdaegeub Yeongji Seolgyesa", "El mejor desarrollador inmobiliario", "The World's Best Engineer", "El Mejor Ingeniero del Mundo", "역영설", "The Greatest Estate Builder", "The Greatest Estate Contractor", "The Greatest Territory Designer", "Yeokdaegeup Yeongji Seolgyesa", "TGED", "史上第一领地设计师", "Самый выдающийся проектировщик недвижимости", "أعظم مطور عقاري", "Kỷ Lục Gia Thiết Kế Lãnh Địa", "Đại Số Lượng Lãnh Địa Thiết Kế Sư", "Le Plus Grand Développeur de Domaine", "El Mejor Diseñador de Fincas", "El Mejor Desarrollador de Fincas", "O Maior Desenvolvedor de Propriedades", "Pengembang Real Estat Terhebat", "นักออกแบบที่ดินที่ยิ่งใหญ่ที่สุด"]

    private static func estate(heading: String? = nil, marker: String = "- ", titles: [String] = estateTitles) -> String {
        [estateStats, estateSummary, heading].compactMap { $0 }.joined(separator: "\n\n") + (heading == nil ? "\n\n" : "\n") + titles.map { marker + $0 }.joined(separator: "\n")
    }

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

    /// Tags are remembered: asking again, as each redraw of a series page does, gives the same answers.
    @Test func languageTagsRemembered() {
        let titles = Self.overgeared.components(separatedBy: " • ")
        let first = titles.map(TitleLanguage.tag)
        TitleLanguage.warmUp()
        #expect(titles.map(TitleLanguage.tag) == first)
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

    @Test func dashListWithoutHeading() {
        let parsed = SeriesDescription.parse(Self.estate(), title: Self.estateTitle)
        #expect(parsed.summary == Self.estateSummary)
        #expect(parsed.alternativeTitles == Self.estateTitles)
        #expect(parsed.stats == [.init(label: "Rank", value: "#3"), .init(label: "Rating", value: "9.91"), .init(label: "Bookmarks", value: "117.8K")])
    }

    @Test func bulletListWithHeading() {
        for marker in ["- ", "• ", "* "] {
            let parsed = SeriesDescription.parse(Self.estate(heading: "Alternative Titles:", marker: marker), title: Self.estateTitle)
            #expect(parsed.summary == Self.estateSummary)
            #expect(parsed.alternativeTitles == Self.estateTitles)
        }
        // "Also known as" on its own line, and a blank line between the heading and the list.
        let spaced = SeriesDescription.parse("Story.\n\nAlso known as\n\n- One\n- Two")
        #expect(spaced.summary == "Story.")
        #expect(spaced.alternativeTitles == ["One", "Two"])
        let associated = SeriesDescription.parse("Story.\nAssociated names\n• One\n• Two")
        #expect(associated.alternativeTitles == ["One", "Two"])
    }

    @Test func bulletTitlesAreCleanedAndTheMainTitleDropped() {
        let parsed = SeriesDescription.parse("Story.\n\n-   The Greatest Estate Developer \n•\tSolo Leveling, Vol. 1\n- Overgeared", title: "the greatest estate developer")
        #expect(parsed.alternativeTitles == ["Solo Leveling, Vol. 1", "Overgeared"])
        #expect(parsed.summary == "Story.")
    }

    @Test func bulletsThatAreNotTitlesStay() {
        // One bullet, a sentence, and a list followed by more story are all story.
        let one = "Story.\n\n- Only one"
        #expect(SeriesDescription.parse(one).summary == one)
        let notes = "Story.\n\n- Updates every Monday.\n- Hiatus in July."
        #expect(SeriesDescription.parse(notes).summary == notes)
        let middle = "Story.\n\n- One\n- Two\n\nThe end."
        #expect(SeriesDescription.parse(middle).alternativeTitles.isEmpty)
        #expect(SeriesDescription.parse("Story.\n\n--\n---").summary == "Story.\n\n--\n---")
    }

    @Test func creditBulletsStayInTheDescription() {
        let credits = "Story.\n\n- Translator: Kim\n- Raws: Naver"
        let parsed = SeriesDescription.parse(credits)
        #expect(parsed.summary == credits)
        #expect(parsed.alternativeTitles.isEmpty)
        // A credit at the end of the run keeps it out; titles above it are not lifted either.
        let mixed = "Story.\n\n- One\n- Two\n- Translator: Kim"
        #expect(SeriesDescription.parse(mixed).alternativeTitles.isEmpty)
        // Under a heading the list is explicit, so a title with a subtitle still counts.
        let headed = SeriesDescription.parse("Story.\n\nAlternative Titles:\n- Solo Leveling: Ragnarok\n- Only I Level Up")
        #expect(headed.alternativeTitles == ["Solo Leveling: Ragnarok", "Only I Level Up"])
    }

    /// The Beginning After The End as a MangaDex-style source sends it: link labels left over once the links are stripped.
    @Test func linkListsUnderTheirOwnLabelStay() {
        let links = "Story.\n\n---\n\nOriginal Webcomic:\n- Digital\n- Volumes\n\nOfficial Translations:\n- Japanese\n- Spanish\n- Korean:\n- Daum\n- KakaoPage"
        let parsed = SeriesDescription.parse(links)
        #expect(parsed.alternativeTitles.isEmpty)
        // The whole section after the rule is link names with their links gone, so it leaves the summary.
        #expect(parsed.summary == "Story.")
        // Without a rule, or with prose after it, the text stays.
        let unruled = "Story.\n\nOfficial Translations:\n- Japanese\n- Spanish"
        #expect(SeriesDescription.parse(unruled).summary == unruled)
        let prose = "Story.\n\n---\n\nNote:\nUpdates every Monday."
        #expect(SeriesDescription.parse(prose).summary == prose)
        // A bare bullet list after the rule is still a title list.
        #expect(SeriesDescription.parse("Story.\n\n---\n- One\n- Two").alternativeTitles == ["One", "Two"])
        // A labelled list, or one with a bullet that is itself a label, is not a closing run of titles.
        #expect(SeriesDescription.parse("Story.\n\nTranslations:\n- Japanese\n- Spanish").alternativeTitles.isEmpty)
        #expect(SeriesDescription.parse("Story.\n\n- Korean:\n- Daum\n- KakaoPage").alternativeTitles.isEmpty)
        // Other spellings of the heading are still headings.
        for heading in ["Alternate Titles:", "Synonyms:", "Other Name:"] {
            let parsed = SeriesDescription.parse("Story.\n\n\(heading)\n- One\n- Two")
            #expect(parsed.alternativeTitles == ["One", "Two"])
            #expect(parsed.summary == "Story.")
        }
    }

    @Test func statsLineLeavesTheSummary() {
        let parsed = SeriesDescription.parse("Rank: #12 • Rating: 8.5\n\nA hero rises.")
        #expect(parsed.summary == "A hero rises.")
        #expect(parsed.stats == [.init(label: "Rank", value: "#12"), .init(label: "Rating", value: "8.5")])
        #expect(parsed.alternativeTitles.isEmpty)
    }

    @Test func plainColonLinesAreNotStats() {
        for text in ["Note: it ends well", "Note: a • b", "Story.\nRank: #3 • Rating: 9.91", "Alternative Titles: A • B: C"] {
            #expect(SeriesDescription.parse(text).stats.isEmpty, "\(text)")
        }
        #expect(SeriesDescription.parse("Story.\nRank: #3 • Rating: 9.91").summary == "Story.\nRank: #3 • Rating: 9.91")
    }

    @Test func estateTitlesInTheReadersLanguages() {
        let titles = SeriesDescription.parse(Self.estate(), title: Self.estateTitle).alternativeTitles
        let english = TitlePreferences(languages: ["en"]).split(titles, sourceLanguage: "ko")
        #expect(english.shown == ["The Greatest Estate Designer", "Loco Frontera", "Yeogdaegeub Yeongji Seolgyesa", "The World's Best Engineer", "The Greatest Estate Builder", "The Greatest Estate Contractor", "The Greatest Territory Designer", "Yeokdaegeup Yeongji Seolgyesa", "TGED"])
        #expect(english.shown.count + english.hidden.count == 30)
        #expect(!english.shown.contains { $0.hasPrefix("-") })
        // The translated titles from the ticket are all hidden for an English reader.
        let translated = ["Đại Số Lượng Lãnh Địa Thiết Kế Sư", "Le Plus Grand Développeur de Domaine", "El Mejor Diseñador de Fincas", "O Maior Desenvolvedor de Propriedades", "Pengembang Real Estat Terhebat", "นักออกแบบที่ดินที่ยิ่งใหญ่ที่สุด"]
        #expect(translated.allSatisfy { english.hidden.contains($0) })
    }
}
