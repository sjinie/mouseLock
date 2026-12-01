import Foundation

struct EdgeInsets: Codable, Equatable {
    var top: Double
    var left: Double
    var bottom: Double
    var right: Double

    static let zero = Self(top: 0, left: 0, bottom: 0, right: 0)
    static let borderless = Self(top: 1, left: 1, bottom: 1, right: 1)
    static let tight = Self(top: 2, left: 2, bottom: 2, right: 2)
    static let windowed = Self(top: 28, left: 2, bottom: 2, right: 2)

    func applied(to rect: CGRect, reserving pixel: CGFloat) -> CGRect {
        func axis(_ start: CGFloat, _ length: CGFloat, _ leading: CGFloat, _ trailing: CGFloat)
            -> (CGFloat, CGFloat) {
            let leading = leading.isFinite ? min(length, max(0, leading)) : 0
            let trailing = trailing.isFinite ? min(length, max(0, trailing)) : 0
            let available = max(0, length - pixel)
            let factor = leading + trailing > available ? available / (leading + trailing) : 1
            return (start + leading * factor, max(min(pixel, length), length - (leading + trailing) * factor))
        }
        let (x, width) = axis(rect.minX, rect.width, left, right)
        let (y, height) = axis(rect.minY, rect.height, top, bottom)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

struct Tuning: Codable, Equatable {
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
    private var lastTimestampNs: UInt64?
    private var emaVx = 0.0
    private var emaVy = 0.0
    private var hasEma = false

    mutating func reset() { self = Self() }
    // Windows 11 default SmoothMouseXCurve / SmoothMouseYCurve, in Q16 units.
    private static let x = [0, 0x6e15, 0x14000, 0x3dc29, 0x280000].map { Double($0) * 3.5 / 65536 }
    private static let y = [0, 0x111fd, 0x42400, 0x12fc00, 0x1bbc000].map { Double($0) * 0.8 / 65536 }

    mutating func delta(_ dx: Double, _ dy: Double, timestampNs: UInt64? = nil, tuning: Tuning, backingScale: Double) -> CGPoint {
        guard tuning.valid, backingScale.isFinite, backingScale > 0,
              dx.isFinite, dy.isFinite else { return .zero }
        let ratio = Double(tuning.targetDPI) / Double(tuning.currentDPI)
        let x = dx * ratio, y = dy * ratio
        var gain = Tuning.gains[tuning.speed - 1]
        if tuning.enhanced {
            var refX = x, refY = y
            if let timestampNs {
                let reference = 0.008
                var dt = reference
                if let previous = lastTimestampNs, timestampNs > previous, timestampNs - previous <= 50_000_000 {
                    dt = max(0.000125, Double(timestampNs - previous) / 1_000_000_000)
                } else {
                    reset()
                }
                lastTimestampNs = timestampNs
                let vx = x / dt, vy = y / dt
                if hasEma {
                    let alpha = 1 - exp(-dt / reference)
                    emaVx += alpha * (vx - emaVx)
                    emaVy += alpha * (vy - emaVy)
                } else {
                    emaVx = vx
                    emaVy = vy
                    hasEma = true
                }
                refX = emaVx * reference
                refY = emaVy * reference
            }
            let distance = max(abs(refX), abs(refY)) + 0.5 * min(abs(refX), abs(refY))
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

func confined(_ point: CGPoint, to rect: CGRect, insets: EdgeInsets = .zero, pixel: CGFloat = 1) -> CGPoint {
    let region = insets.applied(to: rect, reserving: pixel)
    let maxX = max(region.minX, region.maxX - pixel)
    let maxY = max(region.minY, region.maxY - pixel)
    return CGPoint(x: min(max(point.x, region.minX), maxX), y: min(max(point.y, region.minY), maxY))
}

@_disfavoredOverload
func confined(_ point: CGPoint, to rect: CGRect, margin: CGFloat = 0, pixel: CGFloat = 1) -> CGPoint {
    confined(point, to: rect, insets: EdgeInsets(top: margin, left: margin, bottom: margin, right: margin), pixel: pixel)
}

// Preserve relative motion even when absolute cursor travel ends at a window edge.
struct RelativeMovement {
    private var remainder = CGPoint.zero
    mutating func reset() { remainder = .zero }

    mutating func consume(_ delta: CGPoint) -> CGPoint {
        remainder.x += delta.x
        remainder.y += delta.y
        let whole = CGPoint(x: remainder.x.rounded(.towardZero), y: remainder.y.rounded(.towardZero))
        remainder.x -= whole.x
        remainder.y -= whole.y
        return whole
    }
}

struct PollingRateEstimator {
    private var lastTimestampNs: UInt64?
    private var intervalNs = 0.0

    mutating func record(timestampNs: UInt64) {
        if let previous = lastTimestampNs {
            guard timestampNs > previous else { return }
            let interval = timestampNs - previous
            if interval > 100_000_000 {
                intervalNs = 0
            } else if intervalNs == 0 {
                intervalNs = Double(interval)
            } else {
                intervalNs += 0.1 * (Double(interval) - intervalNs)
            }
        }
        lastTimestampNs = timestampNs
    }

    func rate(at timestampNs: UInt64) -> Double {
        guard let previous = lastTimestampNs, timestampNs >= previous,
              timestampNs - previous <= 100_000_000, intervalNs > 0 else { return 0 }
        return 1_000_000_000 / intervalNs
    }
}
