import CoreGraphics
import Testing
@testable import RoomsCore

@Suite struct GestureQueueTests {
    @Test func stepsWaitingAddUpAndKeepTheirPlace() {
        var queue = GestureQueue()
        let point = CGPoint(x: 10, y: 20)
        let movements: [GestureQueue.Movement] = [
            .began(point), .moved(5), .moved(-2), .ended(300, lean: 0), .began(point), .moved(7),
        ]
        let calls = movements.map { queue.add($0) }
        #expect(calls == [true, false, false, false, false, false])
        // The second swipe's steps don't join the first one's.
        let taken = queue.take()
        #expect(taken == [.began(point), .moved(3), .ended(300, lean: 0), .began(point), .moved(7)])
    }

    @Test func callsOnceUntilTaken() {
        var queue = GestureQueue()
        let calls = [queue.add(.moved(1)), queue.add(.moved(1))]
        #expect(calls == [true, false])
        let taken = [queue.take(), queue.take()]
        #expect(taken == [[.moved(2)], []])
        let again = queue.add(.moved(1))
        #expect(again)
    }
}
