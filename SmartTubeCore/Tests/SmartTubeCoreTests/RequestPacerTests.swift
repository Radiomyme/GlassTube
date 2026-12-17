import Foundation
import Testing

@testable import SmartTubeCore

@Suite("Request pacer")
struct RequestPacerTests {
    private let start = ContinuousClock.now

    @Test("Requests start in order, one per interval")
    func paced() {
        var pacer = RequestPacer<Int>(interval: .milliseconds(500))
        pacer.add(1)
        pacer.add(2)
        #expect(pacer.next(now: start) == .start(1))
        #expect(pacer.next(now: start.advanced(by: .milliseconds(250))) == .wait(.milliseconds(250)))
        #expect(pacer.next(now: start.advanced(by: .milliseconds(500))) == .start(2))
        #expect(pacer.next(now: start.advanced(by: .milliseconds(600))) == .idle)
    }

    @Test("A request that waited past its turn starts at once")
    func late() {
        var pacer = RequestPacer<Int>(interval: .milliseconds(500))
        pacer.add(1)
        #expect(pacer.next(now: start) == .start(1))
        pacer.add(2)
        #expect(pacer.next(now: start.advanced(by: .milliseconds(3000))) == .start(2))
    }

    @Test("A removed request takes no turn")
    func removed() {
        var pacer = RequestPacer<Int>(interval: .milliseconds(500))
        pacer.add(1)
        pacer.add(2)
        pacer.add(3)
        pacer.remove(2)
        #expect(pacer.next(now: start) == .start(1))
        #expect(pacer.next(now: start.advanced(by: .milliseconds(500))) == .start(3))
        #expect(pacer.next(now: start.advanced(by: .milliseconds(1000))) == .idle)
    }
}
