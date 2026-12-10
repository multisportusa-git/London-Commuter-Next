import Domain
import Foundation
import Observation

/// T6 (v4 `LocationManager`, split): the rider's one-off position for the app's screens. Device's driver owns the phone's
/// location service and pushes into this model; views read it (`@EnvironmentObject`) and ask through `requestIfNeeded()`.
/// The case names follow the platform's authorization states so v4's screens read the same.
public enum LocationAuthorization: Sendable, Equatable {
    case notDetermined, restricted, denied, authorizedAlways, authorizedWhenInUse
}

@Observable
@MainActor
public final class RiderLocation {
    public private(set) var location: LocationFix?
    public private(set) var status: LocationAuthorization
    /// Change 202 (R285): false when the rider turned Precise Location off.
    public private(set) var isPrecise: Bool
    private let request: @MainActor () -> Void

    public init(status: LocationAuthorization = .notDetermined, isPrecise: Bool = true, location: LocationFix? = nil,
                request: @escaping @MainActor () -> Void) {
        self.status = status; self.isPrecise = isPrecise; self.location = location; self.request = request
    }

    /// v4: requests permission the first time, else starts updates when allowed (the driver decides how).
    public func requestIfNeeded() { request() }

    // MARK: the driver's side
    public func update(location: LocationFix?) { self.location = location }
    public func update(status: LocationAuthorization, isPrecise: Bool) {
        self.status = status; self.isPrecise = isPrecise
        if status == .denied || status == .restricted { location = nil } // Change 202 (R285): permission gone, the fix goes
    }

    // MARK: v4's rules, unchanged (callers pass now)
    public func fixProblem(now: Date) -> LeaveByFix.Problem? {
        LeaveByFix.problem(location, permission: leaveByPermission, precise: isPrecise, now: now)
    }
    public func directionFix(now: Date) -> LocationFix? {
        CommuteResolver.directionFix(location, permission: leaveByPermission, precise: isPrecise, now: now)
    }
    public func trustedFix(now: Date) -> LocationFix? {
        LeaveByFix.trusted(location, permission: leaveByPermission, precise: isPrecise, now: now)
    }
    private var leaveByPermission: LeaveByFix.Permission {
        switch status {
        case .authorizedWhenInUse, .authorizedAlways: .allowed
        case .notDetermined: .notAsked
        default: .off
        }
    }
}
