import Foundation

struct Tuning {
    var currentDPI = 800
    var targetDPI = 800
    var speed = 6
    var enhanced = false
    var windowsScale = 1.0

    static let gains: [Double] = [1/32, 1/16, 1/4, 1/2, 3/4, 1, 1.5, 2, 2.5, 3, 3.5]
    static let steps = [1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20]

    var valid: Bool {
        (1...57343).contains(currentDPI) && (1...57343).contains(targetDPI)
            && (1...11).contains(speed) && (1...4).contains(windowsScale)
    }
}

struct Motion {
    private var previousSegment = 0
    // Windows 11 default SmoothMouseXCurve / SmoothMouseYCurve, in Q16 units.
    private static let x = [0, 0x6e15, 0x14000, 0x3dc29, 0x280000].map { Double($0) * 3.5 / 65536 }
    private static let y = [0, 0x111fd, 0x42400, 0x12fc00, 0x1bbc000].map { Double($0) * 0.8 / 65536 }

    mutating func delta(_ dx: Double, _ dy: Double, tuning: Tuning, backingScale: Double) -> CGPoint {
        let ratio = Double(tuning.targetDPI) / Double(tuning.currentDPI)
        let x = dx * ratio, y = dy * ratio
        var gain = Tuning.gains[tuning.speed - 1]
        if tuning.enhanced {
            let distance = max(abs(x), abs(y)) + 0.5 * min(abs(x), abs(y))
            guard distance > 0 else { return .zero }
            let segment = (1..<4).first { distance <= Self.x[$0] }.map { $0 - 1 } ?? 3
            func gainAt(_ i: Int) -> Double {
                let slope = (Self.y[i+1] - Self.y[i]) / (Self.x[i+1] - Self.x[i])
                return (Self.y[i] + (distance - Self.x[i]) * slope) / distance
            }
            gain = gainAt(segment)
            if segment > previousSegment { gain = (gain + gainAt(previousSegment)) / 2 }
            previousSegment = segment
            gain *= Double(Tuning.steps[tuning.speed - 1]) / 10 * tuning.windowsScale
        }
        return CGPoint(x: x * gain / backingScale, y: y * gain / backingScale)
    }
}

func confined(_ point: CGPoint, to rect: CGRect, margin: CGFloat = 0, pixel: CGFloat = 1) -> CGPoint {
    // The upper edge is exclusive in Quartz; leave room for one backing pixel.
    let xInset = min(margin, max(0, (rect.width - pixel) / 2))
    let yInset = min(margin, max(0, (rect.height - pixel) / 2))
    return CGPoint(x: min(max(point.x, rect.minX + xInset), rect.maxX - pixel - xInset),
                   y: min(max(point.y, rect.minY + yInset), rect.maxY - pixel - yInset))
}

// Preserve relative motion even when absolute cursor travel ends at a window edge.
struct RelativeMovement {
    private var remainder = CGPoint.zero
    mutating func consume(_ delta: CGPoint) -> CGPoint {
        remainder.x += delta.x
        remainder.y += delta.y
        let whole = CGPoint(x: remainder.x.rounded(.towardZero), y: remainder.y.rounded(.towardZero))
        remainder.x -= whole.x
        remainder.y -= whole.y
        return whole
    }
}
