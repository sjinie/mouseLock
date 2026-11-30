import AppKit

@main
struct Checks {
    static func main() {
        var tuning = Tuning()
        var motion = Motion()
        assert(tuning.valid)
        for (index, gain) in Tuning.gains.enumerated() {
            tuning.speed = index + 1
            assert(motion.delta(32, -64, tuning: tuning, backingScale: 1) == CGPoint(x: 32 * gain, y: -64 * gain))
        }
        tuning.speed = 6
        tuning.targetDPI = 400
        assert(motion.delta(8, -4, tuning: tuning, backingScale: 2) == CGPoint(x: 2, y: -1))
        tuning.targetDPI = 800
        tuning.enhanced = true
        let slow = motion.delta(1, 0, tuning: tuning, backingScale: 1).x
        assert(abs(slow - 0.56854) < 0.002)
        let fast = motion.delta(40, 0, tuning: tuning, backingScale: 1).x
        assert(motion.delta(0, 0, tuning: tuning, backingScale: 1) == .zero)
        let steady = motion.delta(-40, 0, tuning: tuning, backingScale: 1).x
        assert(fast > 40 * slow && -steady > fast)
        tuning.windowsScale = 2
        assert(abs(motion.delta(-40, 0, tuning: tuning, backingScale: 2).x - steady) < 1e-8)
        tuning.currentDPI = 0
        assert(!tuning.valid)

        let frame = CGRect(x: -800, y: -100, width: 320, height: 200)
        assert(confined(CGPoint(x: -1000, y: 800), to: frame, margin: 1, pixel: 0.5) == CGPoint(x: -799, y: 98.5))
        let inside = CGPoint(x: -720.25, y: -37.5)
        assert(confined(inside, to: frame) == inside)

        let monitors = [Display(bounds: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 1),
                        Display(bounds: CGRect(x: 100, y: 0, width: 100, height: 100), scale: 2)]
        var cursor = CGPoint(x: 99, y: 50)
        for _ in 0..<100 { cursor.x += 0.25; cursor = Display.project(cursor, onto: monitors) }
        assert(cursor.x == 124)
        var relative = RelativeMovement()
        var travel = 0.0
        for _ in 0..<100 { travel += relative.consume(CGPoint(x: 0.25, y: 0)).x }
        assert(travel == 25)

        var buttons = ButtonSequences()
        assert(!buttons.allow(.leftMouseDown, button: 0, hitTarget: false))
        assert(buttons.blocksDrag(0))
        assert(buttons.allow(.rightMouseDown, button: 1, hitTarget: true))
        assert(!buttons.allow(.leftMouseUp, button: 0, hitTarget: true))
        assert(!buttons.blocksDrag(0))
        assert(buttons.allow(.rightMouseUp, button: 1, hitTarget: false))
        assert(!buttons.allow(.scrollWheel, button: 0, hitTarget: false))
        assert(buttons.allow(.leftMouseUp, button: 0, hitTarget: false), "잠금 전 누른 버튼의 해제")
        print("PASS — 속도 11단계, DPI, 가속, Retina, 경계, 클릭·드래그 차단")
    }
}
