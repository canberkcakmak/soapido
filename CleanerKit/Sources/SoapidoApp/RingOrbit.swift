import Foundation

@MainActor
struct RingOrbit {
    let origin: Double
    let departure: SuspendingClock.Instant
    var turnDuration: Double = Brand.orbitDuration

    func turns(at instant: SuspendingClock.Instant) -> Double {
        origin + (instant - departure).inSeconds / turnDuration
    }
}

extension Duration {
    var inSeconds: Double {
        Double(components.seconds) + Double(components.attoseconds) * 1e-18
    }
}
