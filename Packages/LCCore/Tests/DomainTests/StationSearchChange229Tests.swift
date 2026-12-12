@testable import Domain
import Foundation
import Testing

// Change 229 (R381-R390): smart station search. JB 17 Oct: "search is clunky, results are out of order and confusing,
// and new users and visitors easily pick the wrong station; it must anticipate misspellings and typos, understand
// context, and answer fast". Before: TfL's StopPoint/Search alone (17 Oct, live: "kngs cross" 0 results, "picadilly" 0,
// "saint pancras" 0, "kings x" one bus-stop group), in TfL's order, National Rail appended last.
// The corpus is Y2-search-corpus.md (notes folder), every row here.

@Suite("Change 229: station search corpus (R389)")
struct StationSearchCorpusTests {
    static let search = StationSearch.bundled!

    /// query -> the id that must be the top hit, with no location, saved or recent stations.
    static let corpus: [(String, String)] = [
        ("kings cross", "HUBKGX"), ("kings x", "HUBKGX"), ("kx", "HUBKGX"), ("kngs cross", "HUBKGX"),
        ("kigns cross", "HUBKGX"), ("st pancras", "HUBKGX"), ("saint pancras", "HUBKGX"), ("st pancrass", "HUBKGX"),
        ("King's Cross", "HUBKGX"), ("KINGS CROSS", "HUBKGX"),
        ("picadilly", "940GZZLUPCC"), ("piccadily circus", "940GZZLUPCC"),
        ("leicester sq", "940GZZLULSQ"), ("lester square", "940GZZLULSQ"),
        ("liverpool st", "HUBLST"), ("liv st", "HUBLST"), ("liverpool street", "HUBLST"),
        ("shepherds bush", "HUBSPB"), ("shepards bush", "HUBSPB"), ("shep bush", "HUBSPB"),
        ("earls court", "940GZZLUECT"), ("st jamess park", "940GZZLUSJP"), ("st james park", "940GZZLUSJP"),
        ("queens park", "HUBQPW"),
        ("tcr", "HUBTCR"), ("tottenham ct rd", "HUBTCR"), ("totenham court road", "HUBTCR"),
        ("elephant", "HUBEPH"), ("elephant and castle", "HUBEPH"), ("elephant & castle", "HUBEPH"),
        ("charing x", "HUBCHX"), ("cx", "HUBCHX"),
        ("marylebone", "HUBMYB"), ("marlybone", "HUBMYB"),
        ("gloucester road", "940GZZLUGTR"), ("glouster road", "940GZZLUGTR"),
        ("southwark", "940GZZLUSWK"), ("suthark", "940GZZLUSWK"),
        ("greenwich", "HUBGNW"), ("grenwich", "HUBGNW"),
        ("north greenwich", "HUBNGW"), ("n greenwich", "HUBNGW"),
        ("canary wharf", "HUBCAW"), ("canary warf", "HUBCAW"),
        ("stratford", "HUBSRA"), ("stratfrod", "HUBSRA"),
        ("waterloo", "HUBWAT"), ("watreloo", "HUBWAT"),
        ("bank", "HUBBAN"), ("victoria", "HUBVIC"),
        ("london bridge", "HUBLBG"), ("ldn bridge", "HUBLBG"),
        ("clapham jct", "HUBCLJ"), ("clapham junc", "HUBCLJ"), ("clapham junction", "HUBCLJ"),
        ("charlton", "CTN"), ("ctn", "CTN"),
        ("highbury", "HUBHHY"), ("harrow on the hill", "HUBHOH"),
        ("heathrow t5", "HUBHX5"), ("heathrow terminal 2", "HUBH13"),
        ("walthamstow", "HUBWHC"), ("woolwich", "910GWOLWXR"), ("woolwhich", "910GWOLWXR"),
        ("custom house", "HUBCUS"), ("hammersmith", "HUBHMS"),
    ]

    @Test(arguments: corpus)
    func topHit(_ query: String, _ id: String) {
        let got = Self.search.local(query).stations.map(\.id)
        #expect(got.first == id, "'\(query)': top \(got.first ?? "none"), want \(id); got \(got.prefix(4))")
    }

    @Test func twoLettersSuggestTheBigPlaceInTheFirstSix() {
        let got = Self.search.local("ki").stations.prefix(6).map(\.id)
        #expect(got.contains("HUBKGX"), "\(got)")
    }

    /// R385: a near name is not taken for the place asked for.
    @Test(arguments: [("bank", "940GZZLUEMB"), ("victoria", "HUBRVC"), ("north greenwich", "HUBGNW"),
                      ("greenwich", "HUBNGW"), ("stratford", "940GZZDLSHS"), ("woolwich", "HUBWWA")])
    func mustNotBeTop(_ query: String, _ id: String) {
        #expect(Self.search.local(query).stations.first?.id != id, "'\(query)' must not put \(id) first")
    }

    /// Two places of one name are both shown, together, and their lines tell them apart.
    @Test func bothEdgwareRoadsAreShownTogetherWithTheirLines() throws {
        let got = Self.search.local("edgware road").stations
        #expect(Set(got.prefix(2).map(\.id)) == ["940GZZLUERB", "940GZZLUERC"], "\(got.map(\.id))")
        let bakerloo = try #require(got.first { $0.id == "940GZZLUERB" })
        #expect(bakerloo.lines == ["Bakerloo"])
    }

    /// A TfL place first, then the National Rail board of the same name.
    @Test func theHubComesBeforeTheNationalRailBoardOfOneName() {
        let got = Self.search.local("london bridge").stations.map(\.id)
        #expect(Array(got.prefix(2)) == ["HUBLBG", "LBG"], "\(got)")
    }

    // Change 244 (D3): "lb" is what a rider types for London Bridge; the phone ranked it 7th, behind every name that merely
    // contains the letters (Holborn, Kilburn, Royal Albert: the broker's substring order).
    @Test func twoLettersThatAreTheInitialsOfAPlaceFindIt() {
        for (query, hub) in [("lb", "HUBLBG"), ("LB", "HUBLBG")] {
            let r = Self.search.local(query)
            #expect(r.stations.prefix(3).map(\.id).contains(hub), "'\(query)': \(r.stations.map(\.id))")
            #expect(!r.topIsSure, "initials are a guess: Return leaves it alone")
        }
    }

    @Test func initialsNeverBeatARealPrefixOrAlias() {
        #expect(Self.search.local("ki").stations.first?.id == "HUBKGX")
        #expect(Self.search.local("kx").stations.first?.id == "HUBKGX")
    }

    // Change 244 (D4): nothing found locally leaves no top guess for Return to open (the phone opened the broker's first row).
    @Test func noLocalAnswerIsNeverASureTop() {
        for q in ["zzzzzzzz", "", "a"] { #expect(!Self.search.local(q).topIsSure, "'\(q)'") }
    }

    // Change 246: Return's gate, behaviourally (the earlier check was a string match on the view's source).
    private static func rows(_ ids: [String]) -> [Station] { ids.map { Station(id: $0, name: $0) } }

    @Test func returnAfterABrokerOnlyExactAnswerOpensNothing() {
        let r = Self.search.local("zzzzzzzz")
        #expect(r.stations.isEmpty)
        let shown = Self.rows(["490000001A"])
        #expect(ReturnKey.target(rows: shown, topIsSure: r.topIsSure) == nil, "the broker's first row is not a sure answer")
    }

    @Test func returnWithAGuessOnTopOpensNothing() {
        for q in ["lb", "kngs cross"] {
            let r = Self.search.local(q)
            #expect(!r.stations.isEmpty && !r.topIsSure, "'\(q)'")
            #expect(ReturnKey.target(rows: r.stations, topIsSure: r.topIsSure) == nil, "'\(q)'")
        }
    }

    @Test func returnWithASureTopOpensIt() {
        for q in ["kings cross", "kx"] {
            let r = Self.search.local(q)
            #expect(r.topIsSure)
            #expect(ReturnKey.target(rows: r.stations, topIsSure: r.topIsSure)?.id == r.stations.first?.id && !r.stations.isEmpty)
        }
        #expect(ReturnKey.target(rows: [], topIsSure: true) == nil, "nothing shown, nothing opened")
    }

    @Test(arguments: ["xyzzy", "a", "", "   ", "🚇🚇", "--", "''", "zzzzzzzz"])
    func nothingFoundOrNotSearched(_ query: String) {
        #expect(Self.search.local(query).stations.isEmpty, "'\(query)'")
    }
}

@Suite("Change 229: reading the query (R383, R385)")
struct StationSearchReadingTests {
    static let search = StationSearch.bundled!

    /// The typed query always goes to the broker (a guess must never hide a real answer: "london eye" is a pier); the
    /// name a typo was read as is asked only when the typed query finds nothing (TfL's search has no typo tolerance).
    @Test func aTypoIsSaidAndTheNameIsAskedOnlyIfTheTypedQueryFindsNothing() {
        let r = Self.search.local("kngs cross")
        #expect(r.topTier == .typo)
        #expect(r.correctedName == "King's Cross & St Pancras International")
        #expect(r.brokerQuery == "kngs cross" && r.alsoAsk == nil)
        #expect(r.askIfEmpty == "King's Cross St. Pancras")
        #expect(!r.topIsSure, "a typo is shown, not opened by a stray Return")
    }

    @Test func aCleanQueryIsNotCorrectedAndGoesToTheBrokerAsTyped() {
        let r = Self.search.local("kings cross")
        #expect(r.correctedName == nil && r.alsoAsk == nil && r.askIfEmpty == nil)
        #expect(r.brokerQuery == "kings cross" && r.topIsSure)
    }

    @Test func anAliasIsSaidAndItsNameIsAlsoAsked() {
        let r = Self.search.local("kx")
        #expect(r.correctedName == "King's Cross & St Pancras International")
        #expect(r.brokerQuery == "kx" && r.alsoAsk == "King's Cross St. Pancras" && r.askIfEmpty == nil)
        #expect(r.topIsSure, "an alias is a deliberate short name: Return opens it")
    }

    /// R385 (review 1): near names are not taken for places that are not in the list. Each is either not found
    /// locally, or found only as a sure match; never a guess at a different station, and never a reason to drop the
    /// typed query.
    @Test(arguments: ["london eye", "shooters hill", "kingston", "tower bridge", "harrods", "soho", "buckingham palace",
                      "big ben", "camden market", "wembley stadium"])
    func aPlaceNotInTheListIsNotGuessedAsAnother(_ query: String) {
        let r = Self.search.local(query)
        #expect(r.stations.isEmpty || r.topIsSure, "'\(query)': guessed \(r.stations.first?.name ?? "")")
        #expect(r.brokerQuery == query)
        for bad in ["Liverpool Street", "South Ruislip", "Dalston Kingsland", "Three Bridges", "Haywards Heath", "Shoreham (Kent)"] {
            #expect(r.stations.first?.name != bad, "'\(query)' must not put \(bad) first")
        }
    }

    /// Half a name typed is not a typo of a shorter name: "bank" is Bank, not Bakerloo.
    @Test func halfATypedWordIsNotTakenForAShorterName() {
        let names = Self.search.local("bank").stations.map(\.name)
        #expect(!names.contains { $0.hasPrefix("Bakerloo") }, "\(names)")
        #expect(!Self.search.local("soho").stations.contains { $0.name.hasPrefix("Shoreham") })
    }

    /// "victoria" then "London Victoria", not Royal Victoria between them.
    @Test func theNationalRailBoardSitsUnderItsHub() {
        let got = Self.search.local("victoria").stations.map(\.id)
        #expect(Array(got.prefix(2)) == ["HUBVIC", "VIC"], "\(got)")
    }

    @Test func anAliasTypedInFullRanksWithTheExactNames() {
        #expect(Self.search.local("e and c").stations.first?.id == "HUBEPH")
        #expect(Self.search.local("e c").stations.first?.id == "HUBEPH")
    }

    /// R383: nothing breaks it, and the broker never gets more than 100 characters.
    @Test func anyInputIsSafe() {
        let long = String(repeating: "king's cross ", count: 40)
        let r = Self.search.local(long)
        #expect(r.brokerQuery.count <= 100)
        for q in ["\u{0}", "🙂 bank", "BANK!!!", "b\u{301}ank", "ŝtratford", "12345", "&&&", "(", ")", "( bank )", "t5"] {
            _ = Self.search.local(q)
        }
        #expect(Self.search.local("🙂 bank").stations.first?.id == "HUBBAN")
        #expect(Self.search.local("ŝtratford").stations.first?.id == "HUBSRA", "accents fold")
    }

    @Test func wordsAndForms() {
        #expect(SearchText.words("King's Cross St. Pancras") == ["kings", "cross", "st", "pancras"])
        #expect(SearchText.words("Heathrow T5") == ["heathrow", "t", "5"])
        #expect(SearchText.words("Elephant & Castle") == ["elephant", "and", "castle"])
        #expect(SearchText.keyWords("Bank DLR Station") == ["bank"])
        #expect(SearchText.isSearchable("ki") && !SearchText.isSearchable("k") && !SearchText.isSearchable("🚇 !"))
    }

    @Test func editDistanceCountsASwapAsOne() {
        func d(_ a: String, _ b: String) -> Int { SearchText.editDistance(Array(a.utf8), Array(b.utf8), limit: 3) }
        #expect(d("kigns", "kings") == 1)
        #expect(d("kngs", "kings") == 1)
        #expect(d("shepards", "shepherds") == 2)
        #expect(d("abc", "xyzuvw") == 4, "over the limit stops at limit + 1")
    }

    @Test func soundKeys() {
        #expect(SearchText.soundKey(["lester"]) == SearchText.soundKey(["leicester"]))
        #expect(SearchText.soundKey(["suthark"]) == SearchText.soundKey(["southwark"]))
        #expect(SearchText.soundKey(["bank"]) != SearchText.soundKey(["embankment"]))
    }

    /// R381's check: an earlier row is kept under a new query only when it answers that query.
    @Test func stillMatches() {
        #expect(StationSearch.stillMatches(Station(id: "910GWOLWXR", name: "Woolwich"), query: "woolw"))
        #expect(StationSearch.stillMatches(Station(id: "LBG", name: "London Bridge"), query: "london bridg"))
        #expect(!StationSearch.stillMatches(Station(id: "HUBBAN", name: "Bank"), query: "victoria"))
        #expect(!StationSearch.stillMatches(Station(id: "LBG", name: "London Bridge"), query: "offline"))
        #expect(!StationSearch.stillMatches(Station(id: "LBG", name: "London Bridge"), query: "l"))
    }
}

@Suite("Change 229: context ranking")
struct StationSearchContextTests {
    static let search = StationSearch.bundled!
    /// A station that ranks fourth for "ch" on name alone, so context must lift it.
    static var target: Station { search.local("ch").stations[3] }

    @Test func thereAreEnoughEqualMatchesToLift() {
        #expect(Self.search.local("ch").stations.count >= 5)
    }

    @Test func aSavedStationComesFirstAmongEqualMatches() {
        let t = Self.target
        let got = Self.search.local("ch", context: StationSearchContext(favouriteIDs: [t.id])).stations.map(\.id)
        #expect(got.first == t.id, "\(got.prefix(3)) for \(t.id)")
    }

    @Test func aRecentStationComesFirstAmongEqualMatches() {
        let t = Self.target
        let got = Self.search.local("ch", context: StationSearchContext(recentIDs: ["x", t.id])).stations.map(\.id)
        #expect(got.first == t.id, "\(got.prefix(3)) for \(t.id)")
    }

    @Test func aCloseStationComesFirstAmongEqualMatches() throws {
        let t = Self.target
        let got = Self.search.local("ch", context: StationSearchContext(lat: try #require(t.lat), lon: try #require(t.lon))).stations.map(\.id)
        #expect(got.prefix(2).contains(t.id), "\(got.prefix(3)) for \(t.id)")
    }

    /// Context never puts a worse reading above a better one: "victoria" stays Victoria for someone at Royal Victoria.
    @Test func contextDoesNotBeatAnExactName() {
        let ctx = StationSearchContext(favouriteIDs: ["HUBRVC"], recentIDs: ["HUBRVC"], lat: 51.5091, lon: 0.0181)
        #expect(Self.search.local("victoria", context: ctx).stations.first?.id == "HUBVIC")
    }

    /// R387: no location (denied) is simply no nearness.
    @Test func noLocationIsNoNearness() {
        let a = Self.search.local("ch", context: StationSearchContext(lat: nil, lon: 51.0)).stations.map(\.id)
        #expect(a == Self.search.local("ch").stations.map(\.id))
    }
}

@Suite("Change 229: merging the broker's answer (R386)")
struct StationSearchMergeTests {
    static let search = StationSearch.bundled!

    @Test func localRowsStayFirstAndTheBrokersOwnCopiesAreDropped() {
        let local = Self.search.local("kings cross").stations
        var stopA = Station(id: "490000129D", name: "King's Cross Station", modes: ["bus"])
        stopA.stopLetter = "D"
        var stopE = Station(id: "490000129E", name: "King's Cross Station", modes: ["bus"])
        stopE.stopLetter = "E"
        let broker = [Station(id: "HUBKGX", name: "King's Cross & St Pancras International", modes: ["tube", "bus"]),
                      stopA, Station(id: "940GZZLUKSX", name: "King's Cross St. Pancras Underground Station", modes: ["tube"]),
                      stopE, Station(id: "910GXXX", name: "Somewhere Else", modes: ["overground"])]
        let merged = Self.search.merge(local: local, broker: broker, query: "kings cross")
        #expect(Array(merged.prefix(local.count).map(\.station.id)) == local.map(\.id), "nothing above the thumb moves")
        let rest = merged.dropFirst(local.count).map(\.station.id)
        #expect(rest == ["910GXXX", "490000129D", "490000129E"], "hub and its member dropped; stations, then the stops in order: \(rest)")
    }

    @Test func aQueryForAStopPutsTheStopsFirst() {
        var stop = Station(id: "490000129D", name: "King's Cross Station", modes: ["bus"])
        stop.stopLetter = "D"
        let merged = Self.search.merge(local: [], broker: [Station(id: "910GXXX", name: "X", modes: ["overground"]), stop],
                                       query: "kings cross bus stop")
        #expect(merged.map(\.station.id) == ["490000129D", "910GXXX"])
    }
}

@Suite("Change 229: the shipped list (R384, R390)")
struct StationGazetteerTests {
    @Test func theShippedListIsThereAndWhole() throws {
        let g = try #require(StationGazetteer.bundled)
        #expect(g.entries.count > 700)
        #expect(Set(g.entries.map(\.id)).count == g.entries.count, "ids are unique")
        #expect(g.entries.allSatisfy { $0.lat != nil && $0.lon != nil }, "every entry has a place, for nearness")
        #expect(g.entries.allSatisfy { !$0.modes.isEmpty })
    }

    /// Review 1: tram platforms (9400ZZ...) were listed beside their stations; one place is one entry. Two entries of
    /// one name are only a TfL place and its National Rail board.
    @Test func noPlaceIsListedTwice() throws {
        let g = try #require(StationGazetteer.bundled)
        #expect(!g.entries.contains { $0.id.hasPrefix("9400") }, "tram platforms folded into their stops")
        for (name, group) in Dictionary(grouping: g.entries, by: { ($0.names.first ?? "").lowercased() }) where group.count > 1 {
            #expect(group.filter { !$0.isNationalRail }.count <= 1, "\(name): \(group.map(\.id))")
        }
    }

    /// A hub shows the modes the broker's own search gives it.
    @Test func aHubKeepsNationalRailAndBus() throws {
        let g = try #require(StationGazetteer.bundled)
        let lbg = try #require(g.entries.first { $0.id == "HUBLBG" })
        #expect(lbg.modes.contains("national-rail") && lbg.modes.contains("bus") && lbg.modes.contains("tube"))
    }

    @Test func anUnreadableListIsNoList() {
        #expect(StationGazetteer(json: Data("not json".utf8)) == nil)
        #expect(StationGazetteer(json: Data(#"{"stations":[]}"#.utf8)) == nil)
        #expect(StationGazetteer(json: Data(#"{"other":1}"#.utf8)) == nil)
        let g = StationGazetteer(json: Data(#"{"stations":[{"id":"","names":["X"],"lines":[],"modes":["tube"]},{"id":"A","names":[],"lines":[],"modes":["tube"]},{"id":"B","names":["Bee"],"lines":[],"modes":["tube"]}]}"#.utf8))
        #expect(g?.entries.map(\.id) == ["B"], "entries that could not be shown or opened are left out")
        #expect(StationSearch(gazetteer: g!).local("bee").stations.map(\.id) == ["B"])
    }

    /// R390: every keystroke is matched against the whole list; it must not lag the thumb. The phone target is under
    /// 5 ms a query in a release build; this debug-build guard allows far more and still catches a slip into seconds.
    /// It measures the CPU time the matching used, not the time that passed: on a busy Mac the passing time is mostly other
    /// processes holding the core, and the same code then failed the same limit.
    @Test func matchingIsFast() {
        let search = StationSearch.bundled!
        let queries = StationSearchCorpusTests.corpus.map(\.0)
        let start = Self.threadCPUSeconds()
        for q in queries { _ = search.local(q) }
        let perQuery = (Self.threadCPUSeconds() - start) / Double(queries.count)
        #expect(perQuery > 0, "the thread's CPU clock was not read")
        #expect(perQuery < 0.1, "\(Int(perQuery * 1000)) ms of CPU a query")
    }

    /// CPU time this thread has used so far (the matching is synchronous, so it stays on one thread).
    private static func threadCPUSeconds() -> Double {
        var t = timespec()
        guard clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t) == 0 else { return 0 }
        return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
    }
}

@Suite("Change 229: the legacy list's tidy-up keeps both sides of a road")
struct StationSearchTidyTests {
    /// Before: the legacy tidy-up rebuilt each row from id, name and modes, so a bus stop lost its letter and
    /// "towards", and the second side of the road (same name) was dropped as a duplicate.
    @Test func bothSidesOfARoadStayWithTheirLetters() {
        var a = Station(id: "490001058E", name: "Charlton Station / Woolwich Road", modes: ["bus"])
        a.stopLetter = "E"; a.towards = "Woolwich"
        var b = Station(id: "490001058F", name: "Charlton Station / Woolwich Road", modes: ["bus"])
        b.stopLetter = "F"; b.towards = "Greenwich"
        let out = StationSearchCleanup.tidy([a, b]) { _ in true }
        #expect(out.map(\.id) == ["490001058E", "490001058F"])
        #expect(out.map(\.stopLetter) == ["E", "F"])
        #expect(out.map(\.towards) == ["Woolwich", "Greenwich"])
    }

    @Test func aStationNamedTwiceIsShownOnceHubFirst() {
        let out = StationSearchCleanup.tidy([Station(id: "940GZZLUBNK", name: "Bank Underground Station", modes: ["tube"]),
                                             Station(id: "HUBBAN", name: "Bank", modes: ["tube"]),
                                             Station(id: "LBG", name: "London Bridge", modes: ["national-rail"])]) { _ in true }
        #expect(out.map(\.id) == ["HUBBAN", "LBG"])
        #expect(out.first?.name == "Bank")
    }

    @Test func linesAndPlaceAreKept() {
        var s = Station(id: "940GZZLUERB", name: "Edgware Road (Bakerloo) Underground Station", modes: ["tube"], lat: 51.5, lon: -0.17)
        s.lines = ["Bakerloo"]
        let out = StationSearchCleanup.tidy([s]) { _ in true }
        #expect(out.first?.lines == ["Bakerloo"] && out.first?.lat == 51.5)
        #expect(out.first?.name == "Edgware Road (Bakerloo)")
    }
}
