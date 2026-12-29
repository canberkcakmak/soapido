import CleanerKit
import SwiftUI

struct RingCapsulePlacement: Equatable {
    let start: Double
    let sweep: Double

    static let travelling = RingCapsulePlacement(start: 0, sweep: Brand.capsuleSweep)

    static func resting(head: Double) -> RingCapsulePlacement {
        RingCapsulePlacement(
            start: max(head - Brand.capsuleSweep, 0),
            sweep: min(head, Brand.capsuleSweep)
        )
    }

    static func arrival(from turns: Double, to start: Double) -> Double {
        turns + forwardDistance(from: turns, to: start)
    }

    static func adjustment(from turns: Double, to start: Double) -> Double {
        let forward = forwardDistance(from: turns, to: start)
        return turns + (forward <= 0.5 ? forward : forward - 1)
    }

    static func normalised(_ turns: Double) -> Double {
        turns - turns.rounded(.down)
    }

    private static func forwardDistance(from turns: Double, to start: Double) -> Double {
        let distance = (start - turns).truncatingRemainder(dividingBy: 1)
        return distance < 0 ? distance + 1 : distance
    }
}

struct RingTrace: Equatable {
    let start: Double
    let end: Double
    let isOnRing: Bool

    init(start: Double, end: Double, isOnRing: Bool = true) {
        self.start = start
        self.end = end
        self.isOnRing = isOnRing
    }

    static let blank = RingTrace(start: 0, end: 0, isOnRing: false)

    static func gathered(at head: Double) -> RingTrace {
        RingTrace(start: head, end: head)
    }

    static let departed = RingTrace.blank

    static func laidOut(to head: Double) -> RingTrace {
        RingTrace(start: 0, end: head)
    }
}

@MainActor
struct RingLayDown {
    let head: Double
    let departure: SuspendingClock.Instant
    let duration: Double

    static func arriving(
        to head: Double,
        over distance: Double,
        from departure: SuspendingClock.Instant
    ) -> RingLayDown {
        RingLayDown(
            head: head,
            departure: departure,
            duration: Brand.landingDuration(turns: distance)
        )
    }

    func trace(at instant: SuspendingClock.Instant) -> RingTrace {
        RingTrace(start: 0, end: head * Brand.landingProgress(progress(at: instant)))
    }

    private func progress(at instant: SuspendingClock.Instant) -> Double {
        guard duration > 0 else { return 1 }
        return (instant - departure).inSeconds / duration
    }
}

struct RingReading: View {
    var diameter: CGFloat
    var lineWidth: CGFloat
    var isTravelling: Bool
    var head: Double = 0

    @State private var turns: Double = 0
    @State private var sweep: Double = Brand.capsuleSweep
    @State private var trace: RingTrace = .blank
    @State private var orbit: RingOrbit?
    @State private var layDown: RingLayDown?
    @State private var hasPlaced = false

    private var resting: RingCapsulePlacement { .resting(head: head) }

    var body: some View {
        TimelineView(.animation(paused: orbit == nil && layDown == nil)) { _ in
            let now = SuspendingClock().now
            let drawn = layDown?.trace(at: now) ?? trace
            ZStack {
                if drawn.isOnRing {
                    Circle()
                        .trim(from: drawn.start, to: drawn.end)
                        .stroke(
                            Brand.measuredArc,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }

                Circle()
                    .trim(from: 0, to: sweep)
                    .stroke(Brand.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(drawnTurns(at: now) * 360 - 90))
            }
            .frame(width: diameter, height: diameter)
            .readingClockwise()
        }
        .task(id: isTravelling) { await place() }
        .onChange(of: head) { before, after in
            if !isTravelling { land(animated: Self.shows(after - before, on: diameter)) }
        }
    }

    static func shows(_ step: Double, on diameter: CGFloat) -> Bool {
        abs(step) * .pi * diameter >= 1
    }

    private func drawnTurns(at instant: SuspendingClock.Instant) -> Double {
        guard let orbit else { return turns }
        return RingCapsulePlacement.normalised(orbit.turns(at: instant))
    }

    private func place() async {
        let animated = hasPlaced
        hasPlaced = true
        stopLayingDown()
        guard isTravelling else {
            land(animated: animated)
            return await waitForTheArc()
        }

        if animated {
            withAnimation(Brand.settle) { trace = .gathered(at: head) }
            try? await Task.sleep(for: .seconds(Brand.settleDuration))
            guard !Task.isCancelled else { return }
            var departure = Transaction()
            departure.disablesAnimations = true
            withTransaction(departure) { trace = .departed }
        }
        travel(animated: animated)
    }

    private func travel(animated: Bool) {
        orbit = RingOrbit(
            origin: RingCapsulePlacement.normalised(turns),
            departure: SuspendingClock().now
        )
        withAnimation(animated ? Brand.settle : nil) { sweep = Brand.capsuleSweep }
    }

    private func land(animated: Bool) {
        let now = SuspendingClock().now
        let arriving = orbit != nil
        let reached = drawnTurns(at: now)
        orbit = nil

        // Set without an animation: a second one would be added to the first, not replace it.
        var handover = Transaction()
        handover.disablesAnimations = true
        withTransaction(handover) { turns = reached }

        let target = arriving
            ? RingCapsulePlacement.arrival(from: reached, to: resting.start)
            : RingCapsulePlacement.adjustment(from: reached, to: resting.start)

        let distance = target - reached
        let travel = arriving ? Brand.landing(turns: distance) : Brand.settle
        withAnimation(animated ? travel : nil) { turns = target }
        withAnimation(animated ? Brand.settle : nil) { sweep = resting.sweep }
        layOut(to: head, over: distance, from: now, animated: animated, arriving: arriving)
    }

    private func layOut(
        to head: Double,
        over distance: Double,
        from now: SuspendingClock.Instant,
        animated: Bool,
        arriving: Bool
    ) {
        guard arriving, animated else {
            withAnimation(animated ? Brand.settle : nil) { trace = .laidOut(to: head) }
            return
        }
        var handover = Transaction()
        handover.disablesAnimations = true
        withTransaction(handover) {
            trace = .blank
            layDown = .arriving(to: head, over: distance, from: now)
        }
    }

    private func waitForTheArc() async {
        guard let layDown else { return }
        try? await Task.sleep(for: .seconds(layDown.duration))
        guard !Task.isCancelled else { return }
        stopLayingDown()
    }

    private func stopLayingDown() {
        guard let layDown else { return }
        var handover = Transaction()
        handover.disablesAnimations = true
        withTransaction(handover) {
            trace = layDown.trace(at: SuspendingClock().now)
            self.layDown = nil
        }
    }
}
