import CoreGraphics
import Testing
@testable import RoomsCore

private func run(_ ride: inout WheelRide, from: Double, to: Double) -> (moved: Double, finishedAt: Double?, largest: Double) {
    var (moved, largest, t) = (0.0, 0.0, from)
    while t < to {
        t += 1.0 / 120
        let (move, finished) = ride.frame(at: t)
        moved += move
        largest = max(largest, abs(move))
        if finished { return (moved, t, largest) }
    }
    return (moved, nil, largest)
}

@Test func aWheelRidePaysOutEverythingSmoothlyAndEnds() {
    var ride = WheelRide(at: 0)
    ride.turn(120, at: 0)
    let result = run(&ride, from: 0, to: 1)
    #expect(abs(result.moved - 120) < 0.001)
    #expect(result.largest < 40)
    #expect(result.finishedAt.map { $0 >= WheelRide.rest && $0 < 0.4 } == true)
}

@Test func aWheelRideGoesOnWhileTheWheelTurnsAndAnswersTurningBack() {
    var ride = WheelRide(at: 0)
    ride.turn(60, at: 0)
    #expect(run(&ride, from: 0, to: 0.15).finishedAt == nil)
    ride.turn(60, at: 0.15)
    #expect(run(&ride, from: 0.15, to: 0.3).finishedAt == nil)
    ride.turn(500, at: 0.3)
    ride.turn(-60, at: 0.3)
    #expect(ride.direction == -1)
    #expect(ride.frame(at: 0.31).move < 0)
}
