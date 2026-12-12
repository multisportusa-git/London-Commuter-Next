import Application
import SwiftUI

/// M0 audit OBS-2: which slot the trip screen must bring into view. While the trip asks "End this trip?" the question and
/// its two answers (End trip, Keep tracking) are in `tripNow`, which sits below the service notices and can be below the
/// fold at the larger text sizes: the rider must not have to scroll to find "Keep tracking".
public enum TripScrollTarget {
    public static func slot(for model: TripScreenModel) -> SlotID? { model.now.question == nil ? nil : .tripNow }
}
