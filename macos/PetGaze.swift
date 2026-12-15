import Foundation
import CoreGraphics

struct PetGazeZone {
    let eyes: CGPoint
    let radius: CGFloat

    init(pet: CGRect, jiyingying: Bool) {
        // Measured on the 384×416 neutral sprites. Screen Y grows upward.
        let irisCenter = jiyingying ? CGPoint(x: 198, y: 147) : CGPoint(x: 192, y: 170)
        eyes = CGPoint(x: pet.minX + pet.width * irisCenter.x / 384,
                       y: pet.maxY - pet.height * irisCenter.y / 416)
        radius = pet.width * 0.57
    }

    func sample(_ pointer: CGPoint, previous: Int?) -> (near: Bool, turn: Int?) {
        let x = pointer.x - eyes.x
        let y = pointer.y - eyes.y
        let distance = hypot(x, y)
        let retaining = previous != nil
        // A narrow margin avoids cycling at the outer edge. The eye center
        // itself has a small neutral region to avoid a direction flip there.
        guard radius > 0, distance <= radius * (retaining ? 1.07 : 1) else { return (false, nil) }
        guard distance > radius * (retaining ? 0.10 : 0.14) else { return (true, nil) }
        let count = CGFloat(PetGazePlayback.ringSteps)
        let phase = (atan2(y, -x) * count / (2 * .pi) + count).truncatingRemainder(dividingBy: count)
        if let previous {
            let delta = abs(phase - CGFloat(previous))
            if min(delta, count - delta) < 0.64 { return (true, previous) }
        }
        return (true, Int(phase.rounded()) % PetGazePlayback.ringSteps)
    }
}

struct PetGazePlayback {
    private static let spokeSteps = 8
    static let ringSteps = 4 * spokeSteps
    static let atlasFrameCount = 8 * (spokeSteps + 1)
    static let atlasStripCount = (atlasFrameCount + 3) / 4
    static let returnHoldDuration: TimeInterval = 0.25

    private enum Pose: Equatable {
        case center
        case spoke(axis: Int, step: Int)
        case ring(Int)
    }

    private var pose = Pose.center
    private var updatedAt: TimeInterval?
    private var returnHoldUntil: TimeInterval?
    private var stepCredit = 0.0
    private var lastRingDirection = 1
    private var crossingCenter = false
    private(set) var target: Int?

    var isFollowing: Bool { target != nil || pose != .center }
    var isMoving: Bool {
        switch pose {
        case .center: return target != nil
        case .spoke: return true
        case .ring(let turn): return target != turn
        }
    }

    mutating func steer(to turn: Int?, now: TimeInterval) {
        guard target != turn else { return }
        if !isMoving { updatedAt = now; stepCredit = 0 }
        if let turn {
            returnHoldUntil = nil
            if case .ring(let current) = pose {
                crossingCenter = abs(ringDistance(from: current, to: turn)) >= Self.ringSteps / 2 - 2
            }
        } else if pose != .center {
            returnHoldUntil = now + Self.returnHoldDuration
            stepCredit = 0
        }
        target = turn
    }

    mutating func frame(now: TimeInterval) -> Int? {
        let elapsed = min(1.0 / 30, max(0, now - (updatedAt ?? now)))
        updatedAt = now
        guard isMoving else { stepCredit = 0; return atlasFrame }
        if target == nil, let holdUntil = returnHoldUntil {
            if now < holdUntil {
                stepCredit = 0
                return atlasFrame
            }
            returnHoldUntil = nil
        }
        let rate: Double
        if target == nil {
            rate = 24
        } else if case .ring(let turn) = pose, let target, abs(ringDistance(from: turn, to: target)) <= 3 {
            rate = 34
        } else {
            rate = 46
        }
        stepCredit += elapsed * rate
        while stepCredit >= 1 && isMoving {
            stepCredit -= 1
            advance()
        }
        return atlasFrame
    }

    private static func nearestAxis(to turn: Int) -> Int {
        ((turn + spokeSteps / 2) / spokeSteps) % 4
    }

    private func ringDistance(from: Int, to: Int) -> Int {
        let forward = (to - from + Self.ringSteps) % Self.ringSteps
        let half = Self.ringSteps / 2
        if forward == half { return half * lastRingDirection }
        return forward > half ? forward - Self.ringSteps : forward
    }

    private mutating func advance() {
        switch pose {
        case .center:
            crossingCenter = false
            if let target { pose = .spoke(axis: Self.nearestAxis(to: target), step: 1) }
        case .spoke(let axis, let step):
            let at = axis * Self.spokeSteps
            let enter = !crossingCenter && (target.map { turn in
                let chosen = Self.nearestAxis(to: turn) * Self.spokeSteps
                let viaRing = Self.spokeSteps - step + abs(ringDistance(from: at, to: turn))
                let viaCenter = step + Self.spokeSteps + abs(ringDistance(from: chosen, to: turn))
                return viaRing <= viaCenter
            } ?? false)
            if enter {
                pose = step + 1 == Self.spokeSteps ? .ring(at) : .spoke(axis: axis, step: step + 1)
            } else {
                pose = step == 1 ? .center : .spoke(axis: axis, step: step - 1)
            }
        case .ring(let turn):
            let homeAxis = Self.nearestAxis(to: turn)
            let returning = target == nil || crossingCenter
            let targetTurn = (crossingCenter ? nil : target) ?? homeAxis * Self.spokeSteps
            let direction = ringDistance(from: turn, to: targetTurn)
            if direction != 0 {
                lastRingDirection = direction > 0 ? 1 : -1
                pose = .ring((turn + lastRingDirection + Self.ringSteps) % Self.ringSteps)
            } else if returning {
                pose = .spoke(axis: homeAxis, step: Self.spokeSteps - 1)
            }
        }
    }

    private var atlasFrame: Int? {
        let stride = Self.spokeSteps + 1
        switch pose {
        case .center: return nil
        case .spoke(let axis, let step): return axis * stride + step
        case .ring(let turn): return (4 + turn / Self.spokeSteps) * stride + turn % Self.spokeSteps
        }
    }
}
