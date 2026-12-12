@testable import Domain
import Foundation
import Testing

@testable import Presentation
@testable import Application

// K20 (19 Oct): the board row's stop badge is the boarding point `BoardModel.boardingPoint` gives; for a bus it is the platform
// the broker sends, else the row's own `stopLetter`. A mark that is no letter in either place must leave the badge out (an empty
// boarding point is no badge), and a row with a real letter in the other place still shows it.

private func row(platform: String, stopLetter: String?) throws -> BoardRowWire {
    let letter = stopLetter.map { #","stopLetter":"\#($0)""# } ?? ""
    let json = #"{"line":"180","mode":"bus","platform":"\#(platform)","destination":"Erith, Fraser Road","expectedAt":"2026-10-19T20:31:00Z","scheduledAt":"2026-10-19T20:31:00Z","secondsToArrive":300\#(letter)}"#
    return try JSONDecoder().decode(BoardRowWire.self, from: Data(json.utf8))
}

@Suite struct BoardRowStopBadgeK20Tests {
    @Test func aMarkInPlaceOfTheLetterDrawsNoBadge() throws {
        for mark in ["-", "->", "->E", "<-", "→", "–", " - "] {
            #expect(BoardModel.boardingPoint(try row(platform: mark, stopLetter: nil), kind: .stopLetter) == "", "platform \"\(mark)\"")
            #expect(BoardModel.boardingPoint(try row(platform: "", stopLetter: mark), kind: .stopLetter) == "", "stopLetter \"\(mark)\"")
            #expect(BoardModel.boardingPoint(try row(platform: mark, stopLetter: mark), kind: .stopLetter) == "", "both \"\(mark)\"")
        }
    }

    @Test func aRealLetterStillDrawsItsBadge() throws {
        #expect(BoardModel.boardingPoint(try row(platform: "G", stopLetter: nil), kind: .stopLetter) == "G")
        #expect(BoardModel.boardingPoint(try row(platform: "->", stopLetter: "M"), kind: .stopLetter) == "M")
        #expect(BoardModel.boardingPoint(try row(platform: "", stopLetter: "NL"), kind: .stopLetter) == "NL")
    }
}
