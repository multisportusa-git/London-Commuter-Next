import Foundation

// The board's "Your commuter route only" filter (Settings > Boards), as one pure helper (B9). `AppSettings.isOnRoute` only
// matches the saved destination's text against a departure's terminus, which matches nothing at many stops, so a board
// that filtered on it alone said "No departures" while trains ran.

/// How Settings › Boards asks a row to be drawn while every departure is shown: "Bold your route", "Gray everything else".
public enum RouteMark: Sendable, Equatable { case bold, gray }

public enum RouteFilter {
    /// The mark of each row, in order (v4's rule): a row on the route is bold, another is grey. With no row on the route there is
    /// nothing to tell them apart by, so none is marked.
    public static func marks<T>(_ rows: [T], isOnRoute: (T) -> Bool, bold: Bool, gray: Bool) -> [RouteMark?] {
        let onRoute = rows.map(isOnRoute)
        guard onRoute.contains(true) else { return rows.map { _ in nil } }
        return onRoute.map { $0 ? (bold ? .bold : nil) : (gray ? .gray : nil) }
    }

    /// Shown above a board that fell back to every row because the saved destination text matched none of them. It
    /// does not say "none match": `isOnRoute` reads only the terminus text, so that could itself mislead.
    public static let fallbackNote = "Can't tell which of these are on your route \u{00B7} showing all"
    /// Shown when the saved line is on the board but the saved destination text matched none of its rows.
    public static let lineFallbackNote = "Can't tell which of these are on your route \u{00B7} showing your line"

    /// The rows "Your commuter route only" shows, in stages:
    /// 1. rows on the route (line AND destination, `isOnRoute`) when any are: today's behaviour, no note;
    /// 2. a saved line (`hasSavedLine`) with none of those: the rows on that line (`isOnLine`), with `lineFallbackNote`;
    /// 3. a saved line with no rows on the board at all: empty, as today (a suspended line is not hidden by showing
    ///    other lines' trains);
    /// 4. no saved line (a destination text only) and no match: every row, with `fallbackNote`.
    /// An empty board stays empty with no note.
    public static func apply<T>(_ rows: [T], isOnRoute: (T) -> Bool, hasSavedLine: Bool = false,
                                isOnLine: (T) -> Bool = { _ in false }) -> (rows: [T], note: String?) {
        let matches = rows.filter(isOnRoute)
        guard matches.isEmpty, !rows.isEmpty else { return (matches, nil) }
        if hasSavedLine {
            let onLine = rows.filter(isOnLine)
            return onLine.isEmpty ? ([], nil) : (onLine, lineFallbackNote)
        }
        return (rows, fallbackNote)
    }
}
