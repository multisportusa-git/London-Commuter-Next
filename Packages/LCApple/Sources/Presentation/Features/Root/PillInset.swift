import Application
import CoreGraphics
import Foundation

// MARK: The bookkeeping

/// Something that carries a top inset on top of a value of its own (a view controller's `additionalSafeAreaInsets.top`).
@MainActor
protocol InsetTarget: AnyObject {
    var additionalTopInset: CGFloat { get set }
}

/// Remembers each target's own value from before the pill's inset was added, once, keyed by the TARGET (not its
/// window), so a swapped root controller never inherits another's prior and unlock puts everything back exactly.
/// Targets are held weakly; a deallocated one is skipped, and a reused address is told apart by identity.
@MainActor
final class InsetLedger {
    private struct Entry {
        weak var target: (any InsetTarget)?
        let prior: CGFloat
    }

    private var entries: [ObjectIdentifier: Entry] = [:]

    init() {}

    var isEmpty: Bool { entries.isEmpty }

    /// Sets `target` to its own value plus `extra`. Idempotent: applying again changes nothing and never compounds.
    /// `extra` of 0 (or less) puts the target back. Returns whether the target's value changed.
    @discardableResult
    func apply(_ extra: CGFloat, to target: some InsetTarget) -> Bool {
        let key = ObjectIdentifier(target)
        guard extra > 0 else { return restore(target) }
        let prior: CGFloat
        if let entry = entries[key], entry.target === target {
            prior = entry.prior
        } else {
            prior = target.additionalTopInset            // new, or an address reused by a different object
            entries[key] = Entry(target: target, prior: prior)
        }
        let wanted = prior + extra
        guard target.additionalTopInset != wanted else { return false }
        target.additionalTopInset = wanted
        return true
    }

    /// Puts one target back, wherever it is. Returns whether its value changed.
    @discardableResult
    func restore(_ target: some InsetTarget) -> Bool {
        let key = ObjectIdentifier(target)
        guard let entry = entries.removeValue(forKey: key), entry.target === target else { return false }
        guard target.additionalTopInset != entry.prior else { return false }
        target.additionalTopInset = entry.prior
        return true
    }

    /// Puts back every remembered target except the given ones (a sheet that was dismissed or no longer needs the space).
    /// Returns the targets whose value changed.
    @discardableResult
    func restoreAll(except keep: [ObjectIdentifier]) -> [any InsetTarget] {
        var changed: [any InsetTarget] = []
        for (key, entry) in entries where !keep.contains(key) {
            entries[key] = nil
            guard let target = entry.target, target.additionalTopInset != entry.prior else { continue }
            target.additionalTopInset = entry.prior
            changed.append(target)
        }
        return changed
    }

    /// Puts back EVERY remembered target (a hidden window's too). Returns the targets whose value changed.
    @discardableResult
    func restoreAll() -> [any InsetTarget] {
        var changed: [any InsetTarget] = []
        for (_, entry) in entries {
            guard let target = entry.target, target.additionalTopInset != entry.prior else { continue }
            target.additionalTopInset = entry.prior
            changed.append(target)
        }
        entries = [:]
        return changed
    }
}

/// What the controller does each time the wanted inset may have changed: the targets it wants carrying the pill's
/// space (each with its own amount, since each window's safe area differs), or none.
@MainActor
final class PillInsetApplier {
    let ledger = InsetLedger()

    init() {}

    /// Returns the targets whose value changed (to be laid out again).
    @discardableResult
    func sync(_ wanted: [(target: any InsetTarget, extra: CGFloat)]) -> [any InsetTarget] {
        // Nothing wanted: put back EVERYTHING the ledger remembers, not just the targets still wanted. A window that
        // was hidden meanwhile is not in `wanted`, and must not keep a stale inset.
        guard wanted.contains(where: { $0.extra > 0 }) else { return ledger.restoreAll() }
        var changed: [any InsetTarget] = ledger.restoreAll(except: wanted.filter { $0.extra > 0 }.map { ObjectIdentifier($0.target) })
        for item in wanted where ledger.apply(item.extra, to: item.target) { changed.append(item.target) }
        return changed
    }
}

// MARK: Presented controllers (R52)

/// A presented controller (a sheet, a full-screen cover) and where its content starts, in window coordinates.
@MainActor
struct PresentedInsetCandidate {
    let target: any InsetTarget
    /// Window y of the first point the controller's content may use: its view's top plus its own safe area, less the
    /// extra inset this ledger already added (so the figure never feeds back into itself).
    let contentTop: CGFloat
}

extension PillInsetApplier {
    /// Everything that should carry the pill's space: the host window's root controller (`rootExtra`, as before) and each
    /// presented controller whose content starts above the pill's bottom edge (`pillEdge`: the pill's bottom plus
    /// spacing, in window coordinates; 0 with no pill). A sheet that already starts below the pill gets nothing.
    static func wanted(root: (any InsetTarget)?, rootExtra: CGFloat, pillEdge: CGFloat,
                       presented: [PresentedInsetCandidate]) -> [(target: any InsetTarget, extra: CGFloat)] {
        var out: [(target: any InsetTarget, extra: CGFloat)] = []
        if rootExtra > 0, let root { out.append((root, rootExtra)) }
        guard pillEdge.isFinite, pillEdge > 0 else { return out }
        for c in presented where c.contentTop.isFinite {
            let extra = PillInsetPolicy.quantized(pillEdge - c.contentTop)
            if extra > 0 { out.append((c.target, extra)) }
        }
        return out
    }
}
