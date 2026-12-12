import Foundation
import Testing
@testable import Domain

// Ledger R11 (data spike 14 Oct): TfL sends placeholders where it has no value, and the app drew them as data:
// the string "null" for a bus stop's platformName or towards, "Platform Unknown" on 33 of 48 Overground rows,
// a missing destinationName key on tube rows, a direction that is null or "" for trains ending here. Each reads
// as missing (nil, or "" where the field is a plain String) and is never drawn.

@Suite("Placeholders are missing values (R11)")
struct PlaceholderTests {
    @Test func theNormaliserKnowsEveryPlaceholder() {
        for raw in ["", "  ", "null", "NULL", " Null ", "undefined", "nil", "none", "unknown", "Unknown", "n/a", "N/A", "-", "(null)", "<null>"] {
            #expect(Placeholder.clean(raw) == nil, "\"\(raw)\" is no value")
        }
        #expect(Placeholder.clean(nil) == nil)
        #expect(Placeholder.clean("  Stratford ") == "Stratford", "a real value is trimmed, otherwise kept")
        // A real name that merely contains a placeholder word is a name.
        #expect(Placeholder.clean("Nullarbor Road") == "Nullarbor Road")
        #expect(Placeholder.clean("Unknown Pleasures") == "Unknown Pleasures")
    }

    @Test func aPlatformWordWrapsThePlaceholderToo() {
        for raw in ["Platform Unknown", "platform unknown", "Platform null", "Platform", "Platform -", "Platform n/a", "Platform  "] {
            #expect(Placeholder.platform(raw) == nil, "\"\(raw)\"")
        }
        for raw in ["Platform 3", "3", "M", "ML", "9A", "Eastbound - Platform 3"] {
            #expect(Placeholder.platform(raw) != nil, "\"\(raw)\" is a platform")
        }
    }

    @Test func aPlatformPlaceholderIsNotAnnouncedAndNeverShownAsData() {
        #expect(PlatformFormatting.announced("Platform Unknown") == "")
        #expect(PlatformFormatting.announced("null") == "")
        #expect(PlatformFormatting.cleanPlatform("Platform Unknown") == "", "used to show \"Unknown\"")
        #expect(PlatformFormatting.cleanPlatform("Eastbound - Platform 3") == "3")
        #expect(PlatformFormatting.cleanPlatform("Westbound Platform") == "", "the tram's generic name has no number")
    }

    private func decode(_ extra: String) throws -> Departure {
        let json = """
        {"line":"Lioness","mode":"overground","expectedAt":"2026-10-14T08:00:00Z","secondsToArrive":60,\(extra)}
        """
        return try JSONDecoder().decode(Departure.self, from: Data(json.utf8))
    }

    @Test func aDepartureDecodesPlaceholdersAsMissing() throws {
        let d = try decode(#""platform":"Platform Unknown","direction":"null","destination":"null","status":"null","currentLocation":"null","vehicleId":"null","serviceId":"","operator":"null""#)
        #expect(d.platform == "")
        #expect(d.direction == "" && d.directionAbbreviation == "")
        #expect(d.destination == "")
        #expect(d.status == nil && d.currentLocation == nil && d.operatorName == nil)
        #expect(d.vehicleId == nil, "a vehicle called \"null\" would be followed by the tracker")
        #expect(d.serviceId == nil)
    }

    @Test func aMissingDestinationDoesNotFailTheDeparture() throws {
        // Tube rows without a destinationName key (data spike: 5-6 per station).
        let d = try decode(#""platform":"Platform 3""#)
        #expect(d.destination == "" && d.platform == "Platform 3")
        #expect(d.direction == "")
        #expect(d.destinationWithDirection == "")
    }

    @Test func aRealValueSurvives() throws {
        let d = try decode(#""platform":"Eastbound - Platform 3","direction":"Eastbound","destination":"Stratford","vehicleId":"361","status":"On time""#)
        #expect(d.platform == "Eastbound - Platform 3" && d.direction == "Eastbound" && d.destination == "Stratford")
        #expect(d.vehicleId == "361" && d.status == "On time")
        #expect(d.destinationWithDirection == "Stratford · EB")
    }
}
