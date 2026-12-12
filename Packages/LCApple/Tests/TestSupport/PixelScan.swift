// One-pass scans over RGBA bytes (4 per pixel) for the pixel tests (B3, Change 235).
// The tests used `stride(...).filter { Array(rgba[i..<i + 4]) != first }.count`, which allocates an array per pixel: on a
// ~1 M-pixel render in a debug build that is seconds per call, from ~25 call sites, on the main actor, so every other
// main-actor suite waited behind it (notes/B3-timings.md). These read the bytes through an unsafe buffer and allocate nothing.
// Same arithmetic as before; PixelScanTests compares each against the old naive form.

enum PixelScan {
    /// How many pixels satisfy `match(r, g, b, a)`.
    static func count(_ rgba: [UInt8], _ match: (UInt8, UInt8, UInt8, UInt8) -> Bool) -> Int {
        rgba.withUnsafeBufferPointer { b in
            var n = 0
            var i = 0
            while i + 3 < b.count {
                if match(b[i], b[i + 1], b[i + 2], b[i + 3]) { n += 1 }
                i += 4
            }
            return n
        }
    }

    /// How many pixels differ from the first pixel (any channel, alpha included). 0 for fewer than one pixel.
    static func differingFromFirst(_ rgba: [UInt8]) -> Int {
        guard rgba.count >= 4 else { return 0 }
        let (r0, g0, b0, a0) = (rgba[0], rgba[1], rgba[2], rgba[3])
        return count(rgba) { r, g, b, a in r != r0 || g != g0 || b != b0 || a != a0 }
    }

    /// How many pixels differ between two buffers in their first three channels (the alpha byte is ignored), over the shorter.
    static func differingRGB(_ x: [UInt8], _ y: [UInt8]) -> Int {
        let n = Swift.min(x.count, y.count)
        return x.withUnsafeBufferPointer { a in
            y.withUnsafeBufferPointer { b in
                var d = 0
                var i = 0
                while i + 2 < n {                          // the old form sliced [i..<i + 3] for i in stride(0, n, 4)
                    if a[i] != b[i] || a[i + 1] != b[i + 1] || a[i + 2] != b[i + 2] { d += 1 }
                    i += 4
                }
                return d
            }
        }
    }
}
