import AppKit
@testable import Presentation
@testable import Application
@testable import Domain
@testable import LookFeature
@testable import Composition
@testable import TestSupport
import CommuterThemes
import Foundation
import SwiftUI
import Testing

// G4 (JB 20 Oct 21:5x): the lock control is drawn on the new Board, its Platform screen and the trip screen in every
// template x theme, at the default text size, JB's (xxxLarge) and the largest, locked or not. The Chassis draws it in a
// bar of its own above whatever the template arranges, so no template or theme can drop it and no header is narrowed.

@Suite("G4: the lock control is drawn in every template x theme")
@MainActor
struct LockControlG4RenderTests {
    nonisolated static let sizes: [DynamicTypeSize] = [.large, .xxxLarge, .accessibility5]
    static let themes = ["wayfinder", "convoy", "grid", "wireframe"]
    let now = GoldenRender.now

    private func drawn(_ view: AnyView, theme: String, template: Template, size: DynamicTypeSize, locked: Bool = false) -> Set<LockControlScreen> {
        let rec = LockControlRecorder()
        let content = view
            .look(Look(theme: ThemeRegistry.theme(theme), template: template))
            .appLock(AppLockState(isLocked: locked))
            .environment(\.dynamicTypeSize, size)
            .recordingLockControls(into: rec)
        #expect(GoldenRender.png(content) != nil, "\(template.id) x \(theme) \(size): nothing rendered")
        return rec.screens
    }

    @Test(arguments: sizes)
    func theBoardHasTheLock(size: DynamicTypeSize) {
        let board = LabData.model(.f05, now: now)
        for template in TemplateRegistry.all {
            for theme in Self.themes {
                let view = AnyView(BoardScreen(model: board, send: { _ in }, refresh: {}))
                #expect(drawn(view, theme: theme, template: template, size: size) == [.board], "\(template.id) x \(theme) \(size)")
            }
        }
    }

    @Test(arguments: sizes)
    func thePlatformHasTheLock(size: DynamicTypeSize) throws {
        let board = LabData.model(.f05, now: now, tab: .platforms)
        let platform = try #require(board.platformGroups.first.flatMap { board.platformView($0.platform.value) })
        for template in TemplateRegistry.all {
            for theme in Self.themes {
                let view = AnyView(PlatformScreen(model: platform, board: board, send: { _ in }, refresh: {}))
                #expect(drawn(view, theme: theme, template: template, size: size) == [.platform], "\(template.id) x \(theme) \(size)")
            }
        }
    }

    @Test(arguments: sizes)
    func theTripScreenHasTheLock(size: DynamicTypeSize) {
        let trip = TripFixtures.make(.onBoard, now: now)
        for template in TemplateRegistry.all {
            for theme in Self.themes {
                let look = Look(theme: ThemeRegistry.theme(theme), template: template)
                let view = AnyView(TripRoot.tripScreenView(trip, look: look, send: { _ in }, close: {}))
                #expect(drawn(view, theme: theme, template: template, size: size) == [.trip], "\(template.id) x \(theme) \(size)")
            }
        }
    }

    /// G4 7B (JB 21 Oct 00:1x): the new Commute screen has the lock too, live or in setup.
    @Test(arguments: sizes)
    func theCommuteHasTheLock(size: DynamicTypeSize) {
        let live = C237.liveScreen(now: now), setup = C237.setupScreen(now: now)
        for screen in [live, setup] {
            let model = CommuteScreenModel.make(screen, fare: screen.route?.fare, now: now)
            for template in TemplateRegistry.all {
                for theme in Self.themes {
                    let view = AnyView(CommuteScreenView(model: model, send: { _ in }, refresh: {}).environment(\.chassisClock, .fixed(now)))
                    #expect(drawn(view, theme: theme, template: template, size: size) == [.commute], "\(model.phase) \(template.id) x \(theme) \(size)")
                }
            }
        }
    }

    /// G4 7B said "NOT ON NEAR ME SCREEN"; JB 21 Oct 10:1x ("the lock works EVERYWHERE") reverses it: Near me carries the Stations lock.
    @Test func nearMeHasTheStationsLock() {
        let here = NearMeCoordinate(latitude: 51.4865, longitude: 0.0316)
        let model = NearMeModel(
            title: Phrase(.nearMeTitle), mode: .list, status: nil, pinBanner: false, lookupOrigin: here, markers: [], rider: nil, pin: nil,
            framing: .init(points: [here], riderCentred: false), framingRevision: 1, card: nil, emptyCard: nil, sections: [], listNote: nil)
        let find = FindBoardModel.make(query: "", results: .empty(Reason("noQuery")), favourites: [], nearby: [], favouriteIDs: [], now: now)
        for template in TemplateRegistry.all {
            let view = AnyView(NearMeScreen(model: model, find: find, send: { _ in }))
            #expect(drawn(view, theme: "wayfinder", template: template, size: .large) == [.stations], "\(template.id)")
        }
    }

    /// Locked, the control is still drawn (inert, behind the cover), so the screen does not jump when the lock changes.
    @Test func lockedTheControlStaysDrawn() {
        let board = LabData.model(.f05, now: now)
        for template in TemplateRegistry.all {
            let view = AnyView(BoardScreen(model: board, send: { _ in }, refresh: {}))
            #expect(drawn(view, theme: "wayfinder", template: template, size: .xxxLarge, locked: true) == [.board], "\(template.id)")
        }
    }

    /// With no theme (the Chassis accessible board), the lock is there too.
    @Test func theChassisBoardHasTheLock() {
        let rec = LockControlRecorder()
        let content = BoardScreen(model: LabData.model(.f05, now: now), send: { _ in }, refresh: {})
            .environment(\.theme, nil)
            .recordingLockControls(into: rec)
        #expect(GoldenRender.png(content) != nil)
        #expect(rec.screens == [.board])
    }
}
