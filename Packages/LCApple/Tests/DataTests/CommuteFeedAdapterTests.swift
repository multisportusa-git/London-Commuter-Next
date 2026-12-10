@testable import Domain
@testable import Application
@testable import Device
import Foundation
import Testing

// Change 169: every FetchResult case reaches the Commute model as the same case, with its time and reason.
@Suite("CommuteModel feed adapter")
struct CommuteFeedAdapterTests {
    @Test("fresh, stale, refused and offline map one to one")
    func mapsEveryCase() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        if case .fresh(let v, let asOf) = FetchResult<Int>.fresh(3, asOf: at).commuteFeed { #expect(v == 3 && asOf == at) }
        else { Issue.record("fresh") }
        if case .stale(let v, let age, let why) = FetchResult<Int>.stale(4, age: .seconds(90), because: Reason("upstream")).commuteFeed {
            #expect(v == 4 && age == .seconds(90) && why.code == "upstream")
        } else { Issue.record("stale") }
        if case .refused(let why) = FetchResult<Int>.refused(Reason("no_journey")).commuteFeed { #expect(why.code == "no_journey") }
        else { Issue.record("refused") }
        if case .offline(let v, let since) = FetchResult<Int>.offline(lastGood: 5, since: at).commuteFeed { #expect(v == 5 && since == at) }
        else { Issue.record("offline") }
        if case .offline(let v, let since) = FetchResult<Int>.offline(lastGood: nil, since: nil).commuteFeed { #expect(v == nil && since == nil) }
        else { Issue.record("offline, nothing held") }
    }
}
