@testable import Domain
import Foundation

/// R86 (Change 148): N1 towards Thamesmead (outbound) from stop 29 on, as TfL's route sequence lists it (recorded 15 Oct 2026,
/// NP2). The boarding stop of the phone trip is Greenwich Trust School (`boardIndex`); the line ends at Titmuss Avenue.
enum N1Run {
    static let stops: [(id: String, name: String, lat: Double, lon: Double)] = [
        ("490006052E", "Deptford Park School", 51.48826, -0.03893),
        ("490006049E", "Deptford Fire Station", 51.48580, -0.03463),
        ("490007585E", "Abinger Grove", 51.48355, -0.03112),
        ("490018861", "Sayes Court Estate", 51.48213, -0.02816),
        ("490006050C", "Deptford High Street", 51.48124, -0.02499),
        ("490011687D", "Macmillan Students Village", 51.48099, -0.02148),
        ("490005736E", "Creekside", 51.48141, -0.01724),
        ("490010309E", "Creek Road / Norman Road", 51.48150, -0.01435),
        ("490002027A", "Greenwich Town Ctr / Cutty Sark Stn", 51.48152, -0.01112),
        ("490006196F", "National Maritime Museum", 51.48146, -0.00732),
        ("490013764S", "Trafalgar Estate", 51.48324, -0.00200),
        ("490009754K", "Trafalgar Road / Maze Hill", 51.48416, 0.00137),
        ("490005231K", "King William Lane", 51.48487, 0.00366),
        ("490004081J", "Tyler Street", 51.48553, 0.00622),
        ("490007510D", "Vanbrugh Hill", 51.48633, 0.00848),
        ("490009685E", "Marlton Street", 51.48611, 0.01373),
        ("490006356E", "Kemsing Road", 51.48639, 0.01623),
        ("490011398H", "Rainton Road", 51.48674, 0.02117),
        ("490011704E", "Woolwich Road / Victoria Way", 51.48738, 0.02630),
        ("490007093E2", "Woolwich Road / Gallions Road", 51.48779, 0.02975),
        ("490001058E", "Charlton Station / Woolwich Road", 51.48837, 0.03282),
        ("490012854E", "Stone Lake Retail Park", 51.48942, 0.03695),
        ("490010911A", "Woolwich Road / Charlton Lane", 51.49012, 0.03897),
        ("490014923E", "Greenwich Trust School", 51.49129, 0.04140),
        ("490000889Z", "Yateley Street", 51.49223, 0.04420),
        ("490014247E", "Warspite Road", 51.49246, 0.04779),
        ("490006983DE", "Frances Street", 51.49289, 0.05397),
        ("490008802E", "Kingsman Street", 51.49306, 0.05634),
        ("490014928E", "Woolwich Ferry", 51.49369, 0.05901),
        ("490011159Y", "John Wilson Street / Powis Street", 51.49292, 0.06109),
        ("490013616T", "Thomas Street / Greens End", 51.49067, 0.06629),
        ("490001344N1", "Woolwich Arsenal Station", 51.48980, 0.06811),
        ("490014934E", "Woolwich Station", 51.49140, 0.07138),
        ("490009723E", "Maxey Road", 51.49116, 0.07722),
        ("490011069A", "Plumstead Bus Garage", 51.49114, 0.08113),
        ("490001227M", "Plumstead Station", 51.48961, 0.08582),
        ("490008908P", "Lakedale Road", 51.48805, 0.09026),
        ("490011077E1", "Plumstead High Street / Police Station", 51.48691, 0.09512),
        ("490011276E2", "Purrett Road", 51.48614, 0.09842),
        ("490011075E1", "Plumstead Corner / Church Manorway", 51.48578, 0.10085),
        ("490004163N", "Basildon Road / Bostall Hill", 51.48503, 0.10657),
        ("490004835N", "Cassilda Road", 51.48669, 0.10729),
        ("490004162E", "Bostall Gardens", 51.48730, 0.11130),
        ("490004164E", "Mcleod Road / Bostall Lane", 51.48782, 0.11443),
        ("490007459E", "Greening Street", 51.48838, 0.11811),
        ("490005546H", "Conference Road", 51.48885, 0.12086),
        ("490001001Y", "Abbey Wood Station", 51.49163, 0.12152),
        ("490013257A", "Harrow Manorway / Lensbury Way", 51.49449, 0.12108),
        ("490010190N", "Southmere Lake", 51.49789, 0.12102),
        ("490004130N", "Thamesmead / Carlyle Road", 51.50343, 0.11899),
        ("490011113E", "Poplar Place", 51.50545, 0.12009),
        ("490005908E", "Curlew Close", 51.50658, 0.12446),
        ("490009206E", "Lister Walk", 51.50669, 0.12634),
        ("490009550N", "Thamesmead North / Manordene Road", 51.50951, 0.12450),
        ("490010268W", "Nickelby Close", 51.50935, 0.11988),
        ("490008405W", "Hoveton Road", 51.50886, 0.11624),
        ("490013216E", "Linton Mead Primary School", 51.50739, 0.11325),
        ("490013214A", "Thamesmead Town Centre", 51.50743, 0.10897),
        ("490007092G", "Gallions Reach Health Centre", 51.50590, 0.11083),
        ("490007923S", "Hawksmoor School", 51.50400, 0.11148),
        ("490012364S", "Southwood Road", 51.50227, 0.11281),
        ("490013459E", "Titmuss Avenue", 51.50367, 0.11756),
    ]
    static let boardID = "490014923E"
    static let alightID = "490013459E"
    static var boardIndex: Int { stops.firstIndex { $0.id == boardID }! }

    static var sequence: LineSequence {
        LineSequence(lineId: "n1", lineName: "N1", direction: "outbound",
                     stations: stops.map { LineStation(id: $0.id, name: $0.name, lat: $0.lat, lon: $0.lon) }, stationIndex: boardIndex)
    }
}
