import CoreGraphics
import Foundation

/// All offsets and crops are measured in pixels from the top of the image.
struct ScrollStitcher {
    enum Result: Equatable { case accepted(Int), unchanged, unmatched, limit }
    private static let columns = 80
    private var strips = [CGImage]()
    private var last: CGImage?
    private var previous = [UInt8]()
    private var start = 0
    private(set) var height = 0

    mutating func append(_ image: CGImage) -> Result {
        let w = image.width, h = image.height
        guard w >= 90, h >= 100, h <= 30_000, w * h <= 40_000_000 else { return .limit }
        guard let current = Self.profile(image) else { return .unmatched }
        guard let last else {
            self.last = image
            previous = current
            height = h
            return .accepted(h)
        }
        guard w == last.width, h == last.height,
              let dy = offset(current, h: h) else { return .unmatched }
        if dy == 0 { return .unchanged }
        guard height + dy <= min(30_000, 40_000_000 / w) else { return .limit }

        // Join at the middle of the overlap, away from fixed headers and footers.
        // Redraw the strip so it doesn't retain the entire source frame.
        let end = (h + dy) / 2
        let crop = CGRect(x: 0, y: start, width: w, height: end - start)
        guard let portion = last.cropping(to: crop),
              let ctx = Self.bitmap(w, end - start) else { return .limit }
        ctx.draw(portion, in: CGRect(origin: .zero, size: crop.size))
        guard let strip = ctx.makeImage() else { return .limit }
        strips.append(strip)
        start = end - dy
        self.last = image
        previous = current
        height += dy
        return .accepted(height)
    }

    private static func bitmap(_ width: Int, _ height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    func output() -> CGImage? {
        guard let last else { return nil }
        if strips.isEmpty { return last }
        let tail = CGRect(x: 0, y: start, width: last.width, height: last.height - start)
        guard let ctx = Self.bitmap(last.width, height), let bottom = last.cropping(to: tail) else { return nil }
        var y = height
        for strip in strips + [bottom] {
            y -= strip.height
            ctx.draw(strip, in: CGRect(x: 0, y: y, width: strip.width, height: strip.height))
        }
        return ctx.makeImage()
    }

    private static func profile(_ image: CGImage) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: columns * image.height)
        let success = bytes.withUnsafeMutableBytes { data -> Bool in
            guard let ctx = CGContext(data: data.baseAddress, width: columns, height: image.height,
                                      bitsPerComponent: 8, bytesPerRow: columns,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: columns, height: image.height))
            return true
        }
        return success ? bytes : nil
    }

    private func offset(_ current: [UInt8], h: Int) -> Int? {
        let width = Self.columns, margin = h / 10
        // Ignore narrow side gutters, scroll indicators and the top/bottom bars.
        // Count textured rows separately so blank space cannot validate a match.
        func score(_ dy: Int, approximate: Bool) -> Double {
            let end = h - margin - dy
            var error = 0, signal = 0, rows = 0
            let step = approximate ? max(1, (end - margin) / 54) : 1
            for y in stride(from: margin, to: end, by: step) {
                let i = y * width, j = (y + dy) * width
                var low = 255, high = 0, diff = 0
                let dx = approximate ? 3 : 1
                var x = 4
                while x < width - 4 {
                    let a = Int(current[i + x]), b = Int(previous[j + x])
                    diff += abs(a - b)
                    low = min(low, a, b)
                    high = max(high, a, b)
                    x += dx
                }
                let contrast = high - low
                error += diff * dx
                if contrast > 10 {
                    signal += min(contrast, 120)
                    rows += 1
                }
            }
            if !approximate && dy == 0 && error == 0 { return 0 }
            guard rows >= (approximate ? 2 : max(6, (end - margin) / 25)) else { return .infinity }
            return Double(error) / Double(signal * (width - 8))
        }
        if score(0, approximate: false) < 0.006 { return 0 }
        let candidates = (0...h * 3 / 5).map { ($0, score($0, approximate: true)) }
            .filter { $0.1 < 0.12 }.sorted { $0.1 < $1.1 }
        let refined = candidates.prefix(12).map { ($0.0, score($0.0, approximate: false)) }
            .sorted { $0.1 < $1.1 }
        guard let best = refined.first, best.1 < 0.055 else { return nil }
        // Reject repeated patterns without a unique alignment.
        if refined.dropFirst().contains(where: { abs($0.0 - best.0) > 2 && $0.1 < best.1 * 1.3 + 0.003 }) {
            return nil
        }
        return best.0
    }
}
