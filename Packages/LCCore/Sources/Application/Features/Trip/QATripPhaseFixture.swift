import Domain
import Foundation

#if DEBUG

// Change 264 (K9 tooling): the fixture `-qaTripPhase <phase>` opens the trip screen on (TripRoot.wired). The fixtures are
// JB's commute (486 from Nadine Street, Stop M), set against the launch clock, so the at-stop "I'm on" prompt and, after
// it, the on-board stop rows (each opens the stop-detail panel) can be checked on the phone from home.
extension TripFixture {
    public init(qaPhase: QATripPhase) {
        switch qaPhase {
        case .planned: self = .planned
        case .walking: self = .walking
        case .atStop: self = .atStop
        case .boarding: self = .boarding
        case .onBoard: self = .onBoard
        case .alighting: self = .approaching
        case .interchange: self = .interchange
        case .arrived: self = .arrived
        }
    }
}

#endif
