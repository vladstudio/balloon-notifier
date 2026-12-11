import BalloonCore
import Foundation
import Testing

@Suite("CLI Parser")
struct CLIParserTests {
    @Test func parsesOptionsAndSanitizesNewlines() {
        let result = CLIParser.parse(arguments: ["--color", "blue", "--timeout", "12.5", "--wait", "Line 1\nLine 2"])
        guard case .options(let opts) = result else {
            Issue.record("Expected options, got \(result)")
            return
        }
        #expect(opts.color == .blue)
        #expect(opts.timeout == 12.5)
        #expect(opts.wait)
        #expect(!opts.isDetachedRun)
        #expect(opts.message == "Line 1 Line 2")
    }

    @Test func rejectsInvalidTimeoutAndAcceptsClear() {
        #expect(CLIParser.parse(arguments: ["--clear"]) == .clear)
        guard case .error = CLIParser.parse(arguments: ["--timeout", "0", "hi"]) else {
            Issue.record("Expected error for non-positive timeout")
            return
        }
        guard case .error = CLIParser.parse(arguments: ["--timeout", "abc", "hi"]) else {
            Issue.record("Expected error for non-numeric timeout")
            return
        }
    }

    @Test func rejectsEmptyMessage() {
        let result = CLIParser.parse(arguments: ["   \n  "])
        guard case .error = result else {
            Issue.record("Expected error for empty message")
            return
        }
    }

    @Test func rejectsUnknownOption() {
        guard case .error = CLIParser.parse(arguments: ["--bogus", "hi"]) else {
            Issue.record("Expected error for unknown option")
            return
        }
    }
}

@Suite("Physics Engine")
struct PhysicsEngineTests {
    @Test func risesToCeilingAndSettles() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let ceilingY: CGFloat = 875
        let engine = PhysicsEngine(bounds: bounds, ceilingY: ceilingY, plateSize: CGSize(width: 180, height: 42), spawnX: 720)

        // Starts below bottom edge
        #expect(engine.balloonPosition.y < 0)
        #expect(!engine.isSettled)

        // Simulate 8 seconds at 60Hz
        for _ in 0..<(60 * 8) {
            engine.step(deltaTime: 1.0 / 60.0)
        }

        let expectedTop = ceilingY - PhysicsEngine.balloonRadiusY - 4
        #expect(abs(engine.balloonPosition.y - expectedTop) < 3.0)
        #expect(engine.isSettled)

        // Rope segments remain close to rest length
        let pts = engine.ropePoints
        for i in 1..<(pts.count - 1) {
            let dx = pts[i + 1].x - pts[i].x
            let dy = pts[i + 1].y - pts[i].y
            let dist = sqrt(dx * dx + dy * dy)
            #expect(abs(dist - PhysicsEngine.ropeSegmentLength) < 2.0)
        }
    }

    @Test func dragAndReleaseFloatsBackToTop() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let ceilingY: CGFloat = 875
        let engine = PhysicsEngine(bounds: bounds, ceilingY: ceilingY, plateSize: CGSize(width: 160, height: 42), spawnX: 720)

        for _ in 0..<(60 * 8) { engine.step(deltaTime: 1.0 / 60.0) }
        #expect(engine.isSettled)

        // Hit-test balloon and drag it down
        let bPos = engine.balloonPosition
        #expect(engine.hitTest(point: bPos) == .balloon)

        engine.beginDrag(target: .balloon, at: bPos)
        #expect(!engine.isSettled)
        for _ in 0..<30 {
            engine.moveDrag(to: CGPoint(x: 500, y: 300))
            engine.step(deltaTime: 1.0 / 60.0)
        }
        #expect(engine.balloonPosition.y < 520)

        // Release and verify it floats back up and settles
        engine.endDrag()
        for _ in 0..<(60 * 10) { engine.step(deltaTime: 1.0 / 60.0) }
        let expectedTop = ceilingY - PhysicsEngine.balloonRadiusY - 4
        #expect(abs(engine.balloonPosition.y - expectedTop) < 3.0)
        #expect(engine.isSettled)
    }

    @Test func plateHitTestAndNudgeWakesSimulation() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let engine = PhysicsEngine(bounds: bounds, ceilingY: 875, plateSize: CGSize(width: 200, height: 42), spawnX: 720)

        for _ in 0..<(60 * 8) { engine.step(deltaTime: 1.0 / 60.0) }
        #expect(engine.isSettled)

        let plateCenter = engine.plateComPosition
        #expect(engine.hitTest(point: plateCenter) == .plate)
        #expect(engine.hitTest(point: CGPoint(x: 10, y: 10)) == .none)

        engine.nudgePlate(impulseX: 180)
        #expect(!engine.isSettled)
    }

    @Test func draggingPlatePullsBalloonDown() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let engine = PhysicsEngine(bounds: bounds, ceilingY: 875, plateSize: CGSize(width: 180, height: 42), spawnX: 720)

        for _ in 0..<(60 * 8) { engine.step(deltaTime: 1.0 / 60.0) }
        let settledBalloonY = engine.balloonPosition.y

        engine.beginDrag(target: .plate, at: engine.plateComPosition)
        for _ in 0..<45 {
            engine.moveDrag(to: CGPoint(x: 620, y: 240))
            engine.step(deltaTime: 1.0 / 60.0)
        }

        // Pulling the plate down pulls the balloon well below the ceiling
        #expect(engine.balloonPosition.y < settledBalloonY - 250)
        #expect(abs(engine.balloonSquash) < 0.35)
    }

    @Test func updateBoundsClampsOffscreenBalloonAndVisualBoxCoversAssembly() {
        let bigBounds = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let engine = PhysicsEngine(bounds: bigBounds, ceilingY: 1410, plateSize: CGSize(width: 200, height: 42), spawnX: 2300)
        for _ in 0..<(60 * 10) { engine.step(deltaTime: 1.0 / 60.0) }

        // Shrink screen (e.g. external monitor unplugged)
        let smallBounds = CGRect(x: 0, y: 0, width: 1280, height: 800)
        engine.updateBounds(smallBounds, ceilingY: 775)
        #expect(engine.balloonPosition.x <= smallBounds.maxX)
        #expect(engine.balloonPosition.y <= 775)

        let box = engine.visualBoundingBox()
        #expect(box.contains(engine.balloonPosition))
        #expect(box.contains(engine.grommetPosition))
        #expect(box.contains(engine.plateComPosition))
    }
}
