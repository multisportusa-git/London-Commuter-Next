import CoreGraphics
import Foundation

// R37 (Change 130): the On board pill lives in the overlay window at the top of the screen, so on a screen with a
// navigation bar it covered Back and the lock button. The root now RESERVES the pill's space: while the pill shows,
// the window that hosts the app root gets an extra top safe-area inset equal to the pill's height plus spacing, so
// navigation bars (legacy and new) are laid out below the pill. Zero when no pill shows. This file is the pure part:
// the rule (`PillInsetPolicy`) and the bookkeeping that puts every value back (`InsetLedger`, `PillInsetApplier`).
// The UIKit that drives them (additionalSafeAreaInsets on the root view controller) is in OverlayWindow.swift.

public enum PillInsetPolicy {
    /// Clear space left between the pill's bottom edge and the content that starts below it.
    public static let spacing: CGFloat = 4

    /// The exact (unrounded) extra top inset the host window needs so that content starts below the pill; 0 when no
    /// pill shows or anything is not a finite number.
    /// - `pillShowing`: the pill is presented now (a stale frame never reserves space once the pill is gone).
    /// - `pillFrame`: the pill's frame in window coordinates, as last measured; nil until measured.
    /// - `safeAreaTop`: the target window's own top safe area (status bar / island), which content already clears.
    public static func rawTopInset(pillShowing: Bool, pillFrame: CGRect?, safeAreaTop: CGFloat) -> CGFloat {
        guard pillShowing, let frame = pillFrame, safeAreaTop.isFinite else { return 0 }
        let bottom = frame.maxY
        guard bottom.isFinite, frame.minY.isFinite else { return 0 }
        let inset = bottom + spacing - safeAreaTop
        return inset.isFinite ? max(0, inset) : 0
    }

    /// Whole points, rounded up: a fractional measurement can never leave a hairline of overlap.
    public static func quantized(_ raw: CGFloat) -> CGFloat {
        raw.isFinite && raw > 0 ? raw.rounded(.up) : 0
    }

    /// The inset to apply for a pill measurement, in whole points.
    public static func topInset(pillShowing: Bool, pillFrame: CGRect?, safeAreaTop: CGFloat) -> CGFloat {
        quantized(rawTopInset(pillShowing: pillShowing, pillFrame: pillFrame, safeAreaTop: safeAreaTop))
    }

    /// Ignores sub-point jitter in the RAW value (before rounding up), so a re-measure can never start a layout loop
    /// and 102.9 -> 103.1 is not a one-point step.
    public static func settled(previous: CGFloat, proposed: CGFloat) -> CGFloat {
        if proposed == 0 || previous == 0 { return proposed }   // the pill coming and going is never ignored
        return abs(proposed - previous) < 0.5 ? previous : proposed
    }

    /// One step of the controller: from the last settled raw value and a new raw measurement, the settled raw value
    /// to remember and the whole-point inset to apply.
    public static func step(previousRaw: CGFloat, proposedRaw: CGFloat) -> (raw: CGFloat, inset: CGFloat) {
        let raw = settled(previous: previousRaw, proposed: proposedRaw)
        return (raw, quantized(raw))
    }
}
