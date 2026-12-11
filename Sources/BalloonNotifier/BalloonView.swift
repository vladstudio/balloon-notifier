import AppKit
import BalloonCore
import QuartzCore

@MainActor
final class BalloonView: NSView {
    private let message: String
    private let color: BalloonColor
    private let physics: PhysicsEngine
    private weak var panel: OverlayPanel?

    private var screenOrigin: CGPoint
    private var screenSize: CGSize
    private var currentScale: CGFloat
    private var panelWorldRect: CGRect = .zero

    private let ropeLayer = CAShapeLayer()
    private let plateLayer = CALayer()
    private let balloonLayer = CALayer()

    private var displayLink: CADisplayLink?
    private var idleHoverTimer: Timer?
    private var timeoutTimer: Timer?
    private var lastTimestamp: CFTimeInterval = 0

    private var globalMoveMonitor: Any?
    private var localMoveMonitor: Any?
    private var lastHoverTarget: HitTarget = .none

    private var pressStartPoint: CGPoint = .zero
    private var pressTarget: HitTarget = .none
    private var didDrag = false

    // Pop animation state
    private var isPopping = false
    private var popElapsed: CGFloat = 0
    private var popContainerLayer: CALayer?
    private var shockwaveLayer: CAShapeLayer?
    private var shards: [PopShard] = []
    private var plateFallPos: CGPoint = .zero
    private var plateFallVel: CGPoint = .zero
    private var plateFallAngle: CGFloat = 0
    private var plateFallAngVel: CGFloat = 0

    private struct PopShard {
        let layer: CALayer
        var pos: CGPoint
        var vel: CGPoint
        var angle: CGFloat
        var angVel: CGFloat
    }

    init(
        screenFrame: CGRect,
        ceilingY: CGFloat,
        message: String,
        color: BalloonColor,
        scale: CGFloat,
        spawnX: CGFloat?,
        timeout: Double?,
        panel: OverlayPanel
    ) {
        self.message = message
        self.color = color
        self.panel = panel
        self.screenOrigin = screenFrame.origin
        self.screenSize = screenFrame.size
        self.currentScale = scale

        let plateResult = Renderer.renderPlate(text: message, maxWidth: screenFrame.width * 0.70, scale: scale)
        let plateSize = plateResult?.plateSize ?? CGSize(width: 160, height: 42)
        self.physics = PhysicsEngine(
            bounds: CGRect(origin: .zero, size: screenFrame.size),
            ceilingY: ceilingY,
            plateSize: plateSize,
            spawnX: spawnX
        )

        super.init(frame: CGRect(x: 0, y: 0, width: 240, height: 240))
        wantsLayer = true
        setupLayers(balloonImage: Renderer.renderBalloon(color: color, scale: scale), plateResult: plateResult, scale: scale)
        syncLayers()
        installMonitors()
        startDisplayLink()

        if let timeout {
            timeoutTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.triggerPop()
                }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func makeBackingLayer() -> CALayer {
        let root = CALayer()
        root.backgroundColor = nil
        return root
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    func triggerPop() {
        guard !isPopping else { return }
        startPop()
    }

    func handleScreenChange(newFrame: CGRect, newCeilingY: CGFloat, newScale: CGFloat) {
        screenOrigin = newFrame.origin
        screenSize = newFrame.size

        if abs(newScale - currentScale) > 0.01 {
            currentScale = newScale
            rerenderSprites(scale: newScale)
        }

        physics.updateBounds(CGRect(origin: .zero, size: newFrame.size), ceilingY: newCeilingY)
        syncLayers()
        startDisplayLink()
    }

    func tearDown() {
        stopDisplayLink()
        stopIdleHoverTimer()
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        if let m = globalMoveMonitor {
            NSEvent.removeMonitor(m)
            globalMoveMonitor = nil
        }
        if let m = localMoveMonitor {
            NSEvent.removeMonitor(m)
            localMoveMonitor = nil
        }
    }

    private func setupLayers(balloonImage: CGImage?, plateResult: Renderer.PlateRenderResult?, scale: CGFloat) {
        guard let root = layer else { return }

        ropeLayer.fillColor = nil
        ropeLayer.strokeColor = CGColor(red: 0.96, green: 0.93, blue: 0.86, alpha: 0.96)
        ropeLayer.lineWidth = 2.4
        ropeLayer.lineCap = .round
        ropeLayer.lineJoin = .round
        ropeLayer.contentsScale = scale
        ropeLayer.shadowColor = CGColor(red: 0.08, green: 0.06, blue: 0.12, alpha: 1)
        ropeLayer.shadowOpacity = 0.45
        ropeLayer.shadowRadius = 1.6
        ropeLayer.shadowOffset = CGSize(width: 0, height: -1)
        root.addSublayer(ropeLayer)

        applyPlateRender(plateResult, scale: scale)
        root.addSublayer(plateLayer)

        applyBalloonRender(balloonImage, scale: scale)
        root.addSublayer(balloonLayer)
    }

    private func rerenderSprites(scale: CGFloat) {
        let balloonImage = Renderer.renderBalloon(color: color, scale: scale)
        let plateResult = Renderer.renderPlate(text: message, maxWidth: screenSize.width * 0.70, scale: scale)
        if let plateResult {
            physics.plateSize = plateResult.plateSize
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ropeLayer.contentsScale = scale
        applyBalloonRender(balloonImage, scale: scale)
        applyPlateRender(plateResult, scale: scale)
        CATransaction.commit()
    }

    private func applyBalloonRender(_ image: CGImage?, scale: CGFloat) {
        let bSize = Renderer.balloonCanvasSize
        let bCenter = Renderer.balloonCenterInCanvas
        balloonLayer.contents = image
        balloonLayer.contentsScale = scale
        balloonLayer.bounds = CGRect(origin: .zero, size: bSize)
        balloonLayer.anchorPoint = CGPoint(x: bCenter.x / bSize.width, y: bCenter.y / bSize.height)
    }

    private func applyPlateRender(_ plateResult: Renderer.PlateRenderResult?, scale: CGFloat) {
        guard let plateResult else { return }
        plateLayer.contents = plateResult.image
        plateLayer.contentsScale = scale
        plateLayer.bounds = CGRect(origin: .zero, size: plateResult.imageSize)
        plateLayer.anchorPoint = plateResult.anchorPoint
    }

    private func installMonitors() {
        globalMoveMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateHoverFromCurrentCursor()
            }
        }
        localMoveMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved]) { [weak self] event in
            self?.updateHoverFromCurrentCursor()
            return event
        }
    }

    private func startDisplayLink() {
        stopIdleHoverTimer()
        guard displayLink == nil else { return }
        lastTimestamp = 0
        let link = self.displayLink(target: self, selector: #selector(onDisplayLink(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastTimestamp = 0
    }

    /// Low-frequency fallback (4 Hz) when settled so hover still works under macOS Secure Event Input.
    private func startIdleHoverTimer() {
        guard idleHoverTimer == nil, !isPopping else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateHoverFromCurrentCursor()
            }
        }
        timer.tolerance = 0.1
        idleHoverTimer = timer
    }

    private func stopIdleHoverTimer() {
        idleHoverTimer?.invalidate()
        idleHoverTimer = nil
    }

    @objc private func onDisplayLink(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt: CGFloat
        if lastTimestamp == 0 {
            dt = 1.0 / 60.0
        } else {
            dt = CGFloat(min(max(now - lastTimestamp, 0), 1.0 / 20.0))
        }
        lastTimestamp = now

        if isPopping {
            stepPopAnimation(dt: dt)
            return
        }

        physics.step(deltaTime: dt)
        syncLayers()
        updateHoverFromCurrentCursor()

        if physics.isSettled {
            stopDisplayLink()
            startIdleHoverTimer()
        }
    }

    private func setPanelWorldRect(_ rect: CGRect) {
        guard rect != panelWorldRect else { return }
        panelWorldRect = rect
        let screenRect = CGRect(
            x: screenOrigin.x + rect.minX,
            y: screenOrigin.y + rect.minY,
            width: rect.width,
            height: rect.height
        )
        panel?.setFrame(screenRect, display: false)
        frame = CGRect(origin: .zero, size: rect.size)
    }

    private func syncLayers() {
        let box = physics.visualBoundingBox()
        setPanelWorldRect(box)
        let ox = box.minX
        let oy = box.minY

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Balloon position, tilt, and squash-and-stretch
        let bPos = physics.balloonPosition
        balloonLayer.position = CGPoint(x: bPos.x - ox, y: bPos.y - oy)
        let sx = 1.0 + physics.balloonSquash * 0.7
        let sy = 1.0 - physics.balloonSquash * 0.7
        var bTransform = CATransform3DMakeRotation(physics.balloonTilt, 0, 0, 1)
        bTransform = CATransform3DScale(bTransform, sx, sy, 1)
        balloonLayer.transform = bTransform

        // Plate position & pendulum rotation around grommet
        let gPos = physics.grommetPosition
        plateLayer.position = CGPoint(x: gPos.x - ox, y: gPos.y - oy)
        plateLayer.transform = CATransform3DMakeRotation(physics.plateAngle, 0, 0, 1)

        // Rope path inside its own tight bounding box
        let pts = physics.ropePoints
        if pts.count >= 2 {
            var minX = pts[0].x, maxX = pts[0].x
            var minY = pts[0].y, maxY = pts[0].y
            for p in pts.dropFirst() {
                if p.x < minX { minX = p.x }
                if p.x > maxX { maxX = p.x }
                if p.y < minY { minY = p.y }
                if p.y > maxY { maxY = p.y }
            }
            let pad: CGFloat = 10
            let ropeWorldBox = CGRect(
                x: floor(minX - pad),
                y: floor(minY - pad),
                width: ceil(maxX - minX + pad * 2),
                height: ceil(maxY - minY + pad * 2)
            )
            ropeLayer.frame = CGRect(
                x: ropeWorldBox.minX - ox,
                y: ropeWorldBox.minY - oy,
                width: ropeWorldBox.width,
                height: ropeWorldBox.height
            )

            let path = CGMutablePath()
            let rox = ropeWorldBox.minX
            let roy = ropeWorldBox.minY
            path.move(to: CGPoint(x: pts[0].x - rox, y: pts[0].y - roy))
            for i in 1..<(pts.count - 1) {
                let curr = CGPoint(x: pts[i].x - rox, y: pts[i].y - roy)
                let next = CGPoint(x: pts[i + 1].x - rox, y: pts[i + 1].y - roy)
                let mid = CGPoint(x: (curr.x + next.x) * 0.5, y: (curr.y + next.y) * 0.5)
                path.addQuadCurve(to: mid, control: curr)
            }
            let last = pts[pts.count - 1]
            path.addLine(to: CGPoint(x: last.x - rox, y: last.y - roy))
            ropeLayer.path = path
        }

        CATransaction.commit()
    }

    private func worldMousePoint() -> CGPoint {
        let loc = NSEvent.mouseLocation
        return CGPoint(x: loc.x - screenOrigin.x, y: loc.y - screenOrigin.y)
    }

    private func updateHoverFromCurrentCursor() {
        guard let panel else { return }
        if isPopping {
            if !panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = true
            }
            return
        }
        if physics.isDragging {
            if panel.ignoresMouseEvents {
                panel.ignoresMouseEvents = false
            }
            return
        }

        let hit = physics.hitTest(point: worldMousePoint())
        let shouldCapture = (hit != .none)

        if panel.ignoresMouseEvents == shouldCapture {
            panel.ignoresMouseEvents = !shouldCapture
        }

        if hit != lastHoverTarget {
            lastHoverTarget = hit
            switch hit {
            case .balloon:
                NSCursor.pointingHand.set()
            case .plate:
                NSCursor.openHand.set()
            case .none:
                NSCursor.arrow.set()
            }
        }
    }

    // MARK: - Mouse Handling

    override func mouseDown(with event: NSEvent) {
        guard !isPopping else { return }
        let pt = worldMousePoint()
        let hit = physics.hitTest(point: pt)
        guard hit != .none else { return }

        pressStartPoint = pt
        pressTarget = hit
        didDrag = false
        physics.beginDrag(target: hit, at: pt)
        startDisplayLink()
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isPopping, pressTarget != .none else { return }
        let pt = worldMousePoint()
        let dx = pt.x - pressStartPoint.x
        let dy = pt.y - pressStartPoint.y
        if dx * dx + dy * dy > 36 { // > 6pt travel counts as drag
            didDrag = true
        }
        physics.moveDrag(to: pt)
        startDisplayLink()
    }

    override func mouseUp(with event: NSEvent) {
        guard !isPopping, pressTarget != .none else { return }
        let target = pressTarget
        let wasDrag = didDrag

        pressTarget = .none
        didDrag = false
        physics.endDrag()

        if !wasDrag {
            if target == .balloon {
                startPop()
                return
            } else if target == .plate {
                physics.nudgePlate(impulseX: Bool.random() ? 120 : -120)
                startDisplayLink()
            }
        }

        lastHoverTarget = .none
        updateHoverFromCurrentCursor()
    }

    // MARK: - Pop Animation

    private func startPop() {
        isPopping = true
        popElapsed = 0
        stopIdleHoverTimer()
        timeoutTimer?.invalidate()
        timeoutTimer = nil
        panel?.ignoresMouseEvents = true
        NSCursor.arrow.set()

        let center = physics.balloonPosition
        plateFallPos = physics.grommetPosition
        plateFallVel = CGPoint(x: CGFloat.random(in: -30...30), y: -40)
        plateFallAngle = physics.plateAngle
        plateFallAngVel = CGFloat.random(in: -2.2...2.2)

        // Size panel once to cover both the pop burst and the falling plate
        let burstWorldRect = CGRect(x: center.x - 125, y: center.y - 125, width: 250, height: 250)
        let plateReach = hypot(physics.plateSize.width * 0.5, physics.plateSize.height) + 40
        let plateFallWorldRect = CGRect(
            x: plateFallPos.x - plateReach,
            y: plateFallPos.y - plateReach - 180,
            width: plateReach * 2,
            height: plateReach * 2 + 180
        )
        let popPanelRect = burstWorldRect.union(plateFallWorldRect).integral
        setPanelWorldRect(popPanelRect)
        let ox = popPanelRect.minX
        let oy = popPanelRect.minY

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        balloonLayer.isHidden = true
        ropeLayer.isHidden = true
        plateLayer.position = CGPoint(x: plateFallPos.x - ox, y: plateFallPos.y - oy)

        let boxSize: CGFloat = 240
        let container = CALayer()
        container.frame = CGRect(
            x: center.x - ox - boxSize * 0.5,
            y: center.y - oy - boxSize * 0.5,
            width: boxSize,
            height: boxSize
        )
        layer?.addSublayer(container)
        popContainerLayer = container

        let ring = CAShapeLayer()
        ring.frame = container.bounds
        ring.fillColor = nil
        ring.strokeColor = CGColor(red: 1, green: 1, blue: 1, alpha: 0.92)
        ring.lineWidth = 4.0
        container.addSublayer(ring)
        shockwaveLayer = ring

        let p = color.palette
        let shardColor = CGColor(red: p.shard.0, green: p.shard.1, blue: p.shard.2, alpha: 1)
        let highlightColor = CGColor(red: p.highlight.0, green: p.highlight.1, blue: p.highlight.2, alpha: 1)
        let outlineColor = CGColor(red: 0.15, green: 0.12, blue: 0.17, alpha: 0.9)

        let origin = CGPoint(x: boxSize * 0.5, y: boxSize * 0.5)
        var createdShards: [PopShard] = []
        createdShards.reserveCapacity(14)

        for i in 0..<14 {
            let angle = (CGFloat(i) / 14.0) * .pi * 2 + CGFloat.random(in: -0.18...0.18)
            let speed = CGFloat.random(in: 170...340)
            let w = CGFloat.random(in: 8...14)
            let h = CGFloat.random(in: 5...10)

            let shardLayer = CALayer()
            shardLayer.bounds = CGRect(x: 0, y: 0, width: w, height: h)
            shardLayer.cornerRadius = min(w, h) * 0.35
            shardLayer.backgroundColor = (i % 3 == 0) ? highlightColor : shardColor
            shardLayer.borderColor = outlineColor
            shardLayer.borderWidth = 1.2
            shardLayer.position = origin
            container.addSublayer(shardLayer)

            createdShards.append(PopShard(
                layer: shardLayer,
                pos: origin,
                vel: CGPoint(x: cos(angle) * speed, y: sin(angle) * speed),
                angle: CGFloat.random(in: 0...(.pi * 2)),
                angVel: CGFloat.random(in: -12...12)
            ))
        }
        shards = createdShards

        CATransaction.commit()
        startDisplayLink()

        // Failsafe: guarantee exit even if CADisplayLink stalls (e.g. Space switch or display sleep)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.tearDown()
            NSApp.terminate(nil)
        }
    }

    private func stepPopAnimation(dt: CGFloat) {
        let duration: CGFloat = 0.36
        popElapsed += dt
        let t = min(popElapsed / duration, 1.0)
        let easeOut = 1.0 - (1.0 - t) * (1.0 - t)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        if let ring = shockwaveLayer, let container = popContainerLayer {
            let r = 14 + easeOut * 66
            let c = CGPoint(x: container.bounds.midX, y: container.bounds.midY)
            ring.path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil)
            ring.lineWidth = max(0.5, 4.5 * (1.0 - t))
            ring.opacity = Float(max(0, 1.0 - t * 1.25))
        }

        for i in shards.indices {
            shards[i].vel.y -= 780 * dt
            shards[i].vel.x *= 0.96
            shards[i].pos.x += shards[i].vel.x * dt
            shards[i].pos.y += shards[i].vel.y * dt
            shards[i].angle += shards[i].angVel * dt

            let s = max(0.15, 1.0 - t * 0.75)
            shards[i].layer.position = shards[i].pos
            shards[i].layer.transform = CATransform3DScale(
                CATransform3DMakeRotation(shards[i].angle, 0, 0, 1),
                s, s, 1
            )
            shards[i].layer.opacity = Float(max(0, 1.0 - t * t))
        }

        plateFallVel.y -= 920 * dt
        plateFallPos.x += plateFallVel.x * dt
        plateFallPos.y += plateFallVel.y * dt
        plateFallAngle += plateFallAngVel * dt
        plateLayer.position = CGPoint(
            x: plateFallPos.x - panelWorldRect.minX,
            y: plateFallPos.y - panelWorldRect.minY
        )
        plateLayer.transform = CATransform3DMakeRotation(plateFallAngle, 0, 0, 1)
        plateLayer.opacity = Float(max(0, 1.0 - t * 1.1))

        CATransaction.commit()

        if popElapsed >= duration {
            tearDown()
            NSApp.terminate(nil)
        }
    }
}
