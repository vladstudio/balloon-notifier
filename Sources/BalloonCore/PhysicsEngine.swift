import CoreGraphics
import Foundation

public struct Vec2: Sendable, Equatable {
    public var x: CGFloat
    public var y: CGFloat

    public init(_ x: CGFloat = 0, _ y: CGFloat = 0) {
        self.x = x
        self.y = y
    }

    public init(_ point: CGPoint) {
        self.x = point.x
        self.y = point.y
    }

    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }

    public var lengthSquared: CGFloat { x * x + y * y }
    public var length: CGFloat { sqrt(lengthSquared) }

    public static func + (lhs: Vec2, rhs: Vec2) -> Vec2 { Vec2(lhs.x + rhs.x, lhs.y + rhs.y) }
    public static func - (lhs: Vec2, rhs: Vec2) -> Vec2 { Vec2(lhs.x - rhs.x, lhs.y - rhs.y) }
    public static func * (lhs: Vec2, rhs: CGFloat) -> Vec2 { Vec2(lhs.x * rhs, lhs.y * rhs) }
    public static func / (lhs: Vec2, rhs: CGFloat) -> Vec2 { Vec2(lhs.x / rhs, lhs.y / rhs) }
    public static func += (lhs: inout Vec2, rhs: Vec2) { lhs.x += rhs.x; lhs.y += rhs.y }
    public static func -= (lhs: inout Vec2, rhs: Vec2) { lhs.x -= rhs.x; lhs.y -= rhs.y }
}

public enum HitTarget: Sendable, Equatable {
    case none
    case balloon
    case plate
}

public struct PhysicsNode: Sendable {
    public var pos: Vec2
    public var prevPos: Vec2
    public var invMass: CGFloat

    public init(pos: Vec2, mass: CGFloat) {
        self.pos = pos
        self.prevPos = pos
        self.invMass = mass > 0 ? 1.0 / mass : 0
    }
}

public final class PhysicsEngine {
    public static let balloonRadiusX: CGFloat = 36
    public static let balloonRadiusY: CGFloat = 44
    public static let knotOffsetY: CGFloat = 47

    public static let ropeNodeCount = 6 // indices 1...6 (index 6 is plate grommet)
    public static let ropeSegmentLength: CGFloat = 16
    public static let balloonIndex = 0
    public static let firstRopeIndex = 1
    public static let grommetIndex = 6
    public static let plateComIndex = 7

    private static let fixedDt: CGFloat = 1.0 / 120.0
    private static let damping: CGFloat = 0.992
    private static let solverIterations = 6

    public var bounds: CGRect
    public var ceilingY: CGFloat
    public var plateSize: CGSize

    public private(set) var nodes: [PhysicsNode]
    public private(set) var balloonTilt: CGFloat = 0
    public private(set) var balloonSquash: CGFloat = 0
    public private(set) var isSettled: Bool = false

    private var squashVelocity: CGFloat = 0
    private var accumulator: CGFloat = 0
    private var elapsedTime: CGFloat = 0
    private var driftPhase: CGFloat
    private var settledTimer: CGFloat = 0

    private var dragTarget: HitTarget = .none
    private var dragCursor: Vec2 = Vec2()
    private var dragOffset: Vec2 = Vec2()

    public init(bounds: CGRect, ceilingY: CGFloat, plateSize: CGSize, spawnX: CGFloat? = nil) {
        self.bounds = bounds
        self.ceilingY = ceilingY
        self.plateSize = plateSize
        self.driftPhase = CGFloat.random(in: 0...(2 * .pi))

        let margin = max(plateSize.width * 0.5 + 24, Self.balloonRadiusX + 24)
        let minX = bounds.minX + margin
        let maxX = max(minX, bounds.maxX - margin)
        let startX: CGFloat
        if let spawnX {
            startX = min(max(spawnX, minX), maxX)
        } else {
            let spanMin = bounds.minX + bounds.width * 0.22
            let spanMax = bounds.minX + bounds.width * 0.78
            startX = CGFloat.random(in: max(minX, spanMin)...min(maxX, spanMax))
        }

        // Start just below the bottom edge so the balloon slides smoothly into view
        let startBalloonY = bounds.minY - Self.balloonRadiusY - 12
        var initialNodes: [PhysicsNode] = []
        initialNodes.reserveCapacity(8)

        // 0: Balloon center (heavier mass for weighty inertia)
        initialNodes.append(PhysicsNode(pos: Vec2(startX, startBalloonY), mass: 2.4))

        // 1...5: Rope segments, 6: Plate grommet
        var y = startBalloonY - Self.knotOffsetY
        for i in 1...Self.ropeNodeCount {
            y -= Self.ropeSegmentLength
            let mass: CGFloat = (i == Self.grommetIndex) ? 0.85 : 0.08
            initialNodes.append(PhysicsNode(pos: Vec2(startX, y), mass: mass))
        }

        // 7: Plate center of mass
        let comY = y - plateSize.height * 0.5
        initialNodes.append(PhysicsNode(pos: Vec2(startX, comY), mass: 1.45))

        self.nodes = initialNodes
    }

    public var balloonPosition: CGPoint { nodes[Self.balloonIndex].pos.cgPoint }
    public var grommetPosition: CGPoint { nodes[Self.grommetIndex].pos.cgPoint }
    public var plateComPosition: CGPoint { nodes[Self.plateComIndex].pos.cgPoint }

    public var knotPosition: CGPoint {
        let b = nodes[Self.balloonIndex].pos
        let sinT = sin(balloonTilt)
        let cosT = cos(balloonTilt)
        let offsetY = Self.knotOffsetY * (1.0 - balloonSquash * 0.6)
        return CGPoint(x: b.x + sinT * offsetY, y: b.y - cosT * offsetY)
    }

    public var ropePoints: [CGPoint] {
        var pts: [CGPoint] = []
        pts.reserveCapacity(Self.ropeNodeCount + 1)
        pts.append(knotPosition)
        for i in Self.firstRopeIndex...Self.grommetIndex {
            pts.append(nodes[i].pos.cgPoint)
        }
        return pts
    }

    public var plateAngle: CGFloat {
        let g = nodes[Self.grommetIndex].pos
        let c = nodes[Self.plateComIndex].pos
        let raw = atan2(c.x - g.x, g.y - c.y)
        return min(max(raw, -0.95), 0.95)
    }

    public var isDragging: Bool { dragTarget != .none }

    public func updateBounds(_ newBounds: CGRect, ceilingY newCeilingY: CGFloat) {
        bounds = newBounds
        ceilingY = newCeilingY

        let margin = max(plateSize.width * 0.5 + 12, Self.balloonRadiusX + 12)
        let minX = newBounds.minX + margin
        let maxX = max(minX, newBounds.maxX - margin)
        let topLimit = newCeilingY - Self.balloonRadiusY - 4

        let b = nodes[Self.balloonIndex].pos
        let clampedX = min(max(b.x, minX), maxX)
        let clampedY = min(b.y, topLimit)
        let shift = Vec2(clampedX - b.x, clampedY - b.y)
        if shift.lengthSquared > 0.001 {
            for i in nodes.indices {
                nodes[i].pos += shift
                nodes[i].prevPos += shift
            }
        }
        wake()
    }

    /// Tight bounding box covering the balloon, rope, and rotated plate in screen-local space.
    public func visualBoundingBox() -> CGRect {
        let b = balloonPosition
        var rect = CGRect(x: b.x - 62, y: b.y - 72, width: 124, height: 144)

        for p in ropePoints {
            rect = rect.union(CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28))
        }

        let g = grommetPosition
        let plateReach = hypot(plateSize.width * 0.5, plateSize.height) + 22
        let plateBox = CGRect(
            x: g.x - plateReach,
            y: g.y - plateReach,
            width: plateReach * 2,
            height: plateReach * 2
        )
        return rect.union(plateBox).integral
    }

    public func wake() {
        isSettled = false
        settledTimer = 0
    }

    public func hitTest(point: CGPoint, padding: CGFloat = 4) -> HitTarget {
        // 1. Balloon ellipse hit test (checked first since it's the primary pop target)
        let b = nodes[Self.balloonIndex].pos
        let rx = Self.balloonRadiusX * (1.0 + balloonSquash * 0.7) + padding
        let ry = Self.balloonRadiusY * (1.0 - balloonSquash * 0.7) + padding
        let dx = point.x - b.x
        let dy = point.y - b.y
        if (dx * dx) / (rx * rx) + (dy * dy) / (ry * ry) <= 1.0 {
            return .balloon
        }

        // 2. Rotated plate hit test (anchor at grommet top-center)
        let g = nodes[Self.grommetIndex].pos
        let angle = plateAngle
        let cosA = cos(-angle)
        let sinA = sin(-angle)
        let relX = point.x - g.x
        let relY = point.y - g.y
        let localX = relX * cosA - relY * sinA
        let localY = relX * sinA + relY * cosA

        let halfW = plateSize.width * 0.5 + padding
        if abs(localX) <= halfW && localY <= padding && localY >= -(plateSize.height + padding) {
            return .plate
        }

        return .none
    }

    public func beginDrag(target: HitTarget, at point: CGPoint) {
        guard target != .none else { return }
        wake()
        dragTarget = target
        dragCursor = Vec2(point)
        switch target {
        case .balloon:
            dragOffset = nodes[Self.balloonIndex].pos - dragCursor
        case .plate:
            dragOffset = nodes[Self.plateComIndex].pos - dragCursor
        case .none:
            break
        }
    }

    public func moveDrag(to point: CGPoint) {
        guard dragTarget != .none else { return }
        wake()
        dragCursor = Vec2(point)
    }

    public func endDrag() {
        dragTarget = .none
        wake()
    }

    public func nudgePlate(impulseX: CGFloat = 140) {
        wake()
        let dv = impulseX * Self.fixedDt
        nodes[Self.plateComIndex].prevPos.x -= dv
        nodes[Self.grommetIndex].prevPos.x -= dv * 0.5
    }

    public func step(deltaTime: CGFloat) {
        guard !isSettled else { return }
        let clampedDt = min(max(deltaTime, 0), 1.0 / 20.0)
        accumulator += clampedDt

        while accumulator >= Self.fixedDt {
            substep(dt: Self.fixedDt)
            accumulator -= Self.fixedDt
        }
    }

    private func substep(dt: CGFloat) {
        elapsedTime += dt
        let dt2 = dt * dt

        // 1. Verlet integration with forces (buoyancy, gravity, and soft damped drag spring)
        let nearCeiling = (ceilingY - (nodes[Self.balloonIndex].pos.y + Self.balloonRadiusY)) < 24
        let driftAccel: CGFloat = nearCeiling ? 0 : sin(elapsedTime * 1.6 + driftPhase) * 55

        let draggedIndex: Int? = switch dragTarget {
        case .balloon: Self.balloonIndex
        case .plate: Self.plateComIndex
        case .none: nil
        }

        for i in nodes.indices {
            var node = nodes[i]
            let isDraggedNode = (i == draggedIndex)
            let stepDamping: CGFloat = isDraggedNode ? 0.92 : Self.damping
            let vel = (node.pos - node.prevPos) * stepDamping
            node.prevPos = node.pos

            var accel = Vec2(0, 0)
            if i == Self.balloonIndex {
                accel.x = driftAccel
                accel.y = 980 // Buoyancy (gentle, weighty ascent)
            } else if i == Self.grommetIndex {
                accel.y = -450
            } else if i == Self.plateComIndex {
                accel.y = -520
            } else {
                accel.y = -220
            }

            if isDraggedNode {
                // Soft damped spring toward cursor so drag feels heavy and resists twitchiness
                let desired = dragCursor + dragOffset
                let delta = desired - node.pos
                var springAccel = delta * 85.0
                let mag = springAccel.length
                let maxAccel: CGFloat = 12000
                if mag > maxAccel {
                    springAccel = springAccel * (maxAccel / mag)
                }
                accel += springAccel
            }

            node.pos += vel + accel * dt2
            nodes[i] = node
        }

        // 2. Solve PBD distance constraints (inverse-mass weighted so full weight resists drag)
        let plateHalfH = plateSize.height * 0.5
        for _ in 0..<Self.solverIterations {
            solveBalloonRopeConstraint()
            for i in Self.firstRopeIndex..<Self.grommetIndex {
                solveDistanceConstraint(i, i + 1, restLength: Self.ropeSegmentLength)
            }
            solveDistanceConstraint(Self.grommetIndex, Self.plateComIndex, restLength: plateHalfH)
        }

        // 3. Enforce screen bounds once per substep (prevents multi-triggering ceiling bounce)
        enforceBounds(dt: dt)

        // 4. Update balloon squash-and-stretch spring and velocity-driven tilt
        let springK: CGFloat = 190
        let springDamp: CGFloat = 12
        let squashAccel = -springK * balloonSquash - springDamp * squashVelocity
        squashVelocity += squashAccel * dt
        balloonSquash += squashVelocity * dt

        let balloonVx = (nodes[Self.balloonIndex].pos.x - nodes[Self.balloonIndex].prevPos.x) / dt
        let targetTilt = min(max(-balloonVx / 1100, -0.24), 0.24)
        balloonTilt += (targetTilt - balloonTilt) * min(1, dt * 5.5)

        // 5. Check idle sleep condition
        updateSettledState(dt: dt)
    }

    private func solveBalloonRopeConstraint() {
        let iA = Self.balloonIndex
        let iB = Self.firstRopeIndex
        let wA = nodes[iA].invMass
        let wB = nodes[iB].invMass
        let wSum = wA + wB
        guard wSum > 0 else { return }

        let attachA = Vec2(nodes[iA].pos.x, nodes[iA].pos.y - Self.knotOffsetY)
        let delta = nodes[iB].pos - attachA
        let dist = delta.length
        guard dist > 0.0001 else { return }

        let diff = (dist - Self.ropeSegmentLength) / dist
        let corr = delta * diff
        nodes[iA].pos += corr * (wA / wSum)
        nodes[iB].pos -= corr * (wB / wSum)
    }

    private func solveDistanceConstraint(_ iA: Int, _ iB: Int, restLength: CGFloat) {
        let wA = nodes[iA].invMass
        let wB = nodes[iB].invMass
        let wSum = wA + wB
        guard wSum > 0 else { return }

        let delta = nodes[iB].pos - nodes[iA].pos
        let dist = delta.length
        guard dist > 0.0001 else { return }

        let diff = (dist - restLength) / dist
        let corr = delta * diff
        nodes[iA].pos += corr * (wA / wSum)
        nodes[iB].pos -= corr * (wB / wSum)
    }

    private func enforceBounds(dt: CGFloat) {
        // Balloon ceiling & horizontal walls
        let topLimit = ceilingY - Self.balloonRadiusY - 4
        var b = nodes[Self.balloonIndex]
        if b.pos.y > topLimit {
            let vy = (b.pos.y - b.prevPos.y) / dt
            b.pos.y = topLimit
            if vy > 45 {
                // Soft elastic bounce + cartoon squash impulse
                let reflectedVy = -vy * 0.36
                b.prevPos.y = b.pos.y - reflectedVy * dt
                let impact = min(0.24, vy / 1600)
                squashVelocity += impact * 18
            } else {
                // Rest softly at the ceiling
                b.prevPos.y = b.pos.y
            }
            // Mild friction against the top edge
            let vx = b.pos.x - b.prevPos.x
            b.prevPos.x = b.pos.x - vx * 0.92
        }

        let minBalloonX = bounds.minX + Self.balloonRadiusX + 8
        let maxBalloonX = bounds.maxX - Self.balloonRadiusX - 8
        if b.pos.x < minBalloonX {
            let vx = b.pos.x - b.prevPos.x
            b.pos.x = minBalloonX
            b.prevPos.x = b.pos.x + vx * 0.4
        } else if b.pos.x > maxBalloonX {
            let vx = b.pos.x - b.prevPos.x
            b.pos.x = maxBalloonX
            b.prevPos.x = b.pos.x + vx * 0.4
        }
        nodes[Self.balloonIndex] = b

        // Keep plate within horizontal screen bounds once visible
        let plateHalfW = plateSize.width * 0.5 + 6
        let minPlateX = bounds.minX + plateHalfW
        let maxPlateX = max(minPlateX, bounds.maxX - plateHalfW)
        for idx in [Self.grommetIndex, Self.plateComIndex] {
            if nodes[idx].pos.x < minPlateX {
                nodes[idx].pos.x = minPlateX
            } else if nodes[idx].pos.x > maxPlateX {
                nodes[idx].pos.x = maxPlateX
            }
        }
    }

    private func updateSettledState(dt: CGFloat) {
        guard dragTarget == .none else {
            settledTimer = 0
            return
        }

        let topLimit = ceilingY - Self.balloonRadiusY - 4
        let atCeiling = abs(nodes[Self.balloonIndex].pos.y - topLimit) < 3.0
        guard atCeiling, abs(balloonSquash) < 0.005, abs(squashVelocity) < 0.03 else {
            settledTimer = 0
            return
        }

        var maxSpeedSq: CGFloat = 0
        for node in nodes {
            let v = (node.pos - node.prevPos) / dt
            maxSpeedSq = max(maxSpeedSq, v.lengthSquared)
        }

        if maxSpeedSq < 36.0 { // < 6 pt/s
            settledTimer += dt
            if settledTimer >= 0.55 {
                isSettled = true
            }
        } else {
            settledTimer = 0
        }
    }
}
