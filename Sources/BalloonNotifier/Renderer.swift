import AppKit
import BalloonCore
import CoreGraphics

enum Renderer {
    static let balloonCanvasSize = CGSize(width: 108, height: 132)
    /// Center of the balloon body inside `balloonCanvasSize` (AppKit bottom-left origin).
    static let balloonCenterInCanvas = CGPoint(x: 54, y: 74)

    static func renderBalloon(color: BalloonColor, scale: CGFloat) -> CGImage? {
        let size = balloonCanvasSize
        let pxW = Int(ceil(size.width * scale))
        let pxH = Int(ceil(size.height * scale))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let p = color.palette
        let cx = balloonCenterInCanvas.x
        let cy = balloonCenterInCanvas.y
        let rx = PhysicsEngine.balloonRadiusX
        let ry = PhysicsEngine.balloonRadiusY

        let outlineColor = CGColor(red: 0.15, green: 0.12, blue: 0.17, alpha: 0.92)
        let shadowColor = CGColor(red: 0.08, green: 0.06, blue: 0.12, alpha: 0.24)

        // Knot path (small rounded triangle at bottom of balloon)
        let knotTopY = cy - ry + 2
        let knotBottomY = cy - PhysicsEngine.knotOffsetY - 4
        let knotPath = CGMutablePath()
        knotPath.move(to: CGPoint(x: cx - 3.5, y: knotTopY))
        knotPath.addLine(to: CGPoint(x: cx - 7.5, y: knotBottomY))
        knotPath.addQuadCurve(
            to: CGPoint(x: cx + 7.5, y: knotBottomY),
            control: CGPoint(x: cx, y: knotBottomY - 3)
        )
        knotPath.addLine(to: CGPoint(x: cx + 3.5, y: knotTopY))
        knotPath.closeSubpath()

        // Draw knot first (behind body)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -3), blur: 5, color: shadowColor)
        ctx.setFillColor(CGColor(red: p.shadow.0, green: p.shadow.1, blue: p.shadow.2, alpha: 1))
        ctx.addPath(knotPath)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(knotPath)
        ctx.setStrokeColor(outlineColor)
        ctx.setLineWidth(1.8)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()

        // Plump 3D cartoon teardrop balloon path
        let bodyPath = makeBalloonBodyPath(cx: cx, cy: cy, rx: rx, ry: ry)

        // Drop shadow under balloon body
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -5), blur: 9, color: shadowColor)
        ctx.setFillColor(CGColor(red: p.base.0, green: p.base.1, blue: p.base.2, alpha: 1))
        ctx.addPath(bodyPath)
        ctx.fillPath()
        ctx.restoreGState()

        // Clip to body for 3D radial shading + rim light + specular gloss
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()

        let gradColors = [
            CGColor(red: p.highlight.0, green: p.highlight.1, blue: p.highlight.2, alpha: 1),
            CGColor(red: p.base.0, green: p.base.1, blue: p.base.2, alpha: 1),
            CGColor(red: p.shadow.0, green: p.shadow.1, blue: p.shadow.2, alpha: 1),
        ] as CFArray
        let gradLocations: [CGFloat] = [0.0, 0.52, 1.0]
        if let grad = CGGradient(colorsSpace: cs, colors: gradColors, locations: gradLocations) {
            let lightCenter = CGPoint(x: cx - rx * 0.34, y: cy + ry * 0.34)
            let outerCenter = CGPoint(x: cx + rx * 0.12, y: cy - ry * 0.10)
            ctx.drawRadialGradient(
                grad,
                startCenter: lightCenter,
                startRadius: 3,
                endCenter: outerCenter,
                endRadius: ry * 1.28,
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        // Bottom-right bounced rim light crescent
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: p.rim.0, green: p.rim.1, blue: p.rim.2, alpha: 0.42))
        ctx.setLineWidth(5.5)
        ctx.setLineCap(.round)
        ctx.addArc(
            center: CGPoint(x: cx + 2, y: cy - 3),
            radius: rx * 0.84,
            startAngle: -.pi * 0.40,
            endAngle: -.pi * 0.04,
            clockwise: false
        )
        ctx.strokePath()
        ctx.restoreGState()

        // Glossy cartoon specular highlight bean (top-left)
        ctx.saveGState()
        ctx.translateBy(x: cx - rx * 0.40, y: cy + ry * 0.34)
        ctx.rotate(by: 0.46)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.72))
        ctx.fillEllipse(in: CGRect(x: -5.5, y: -12.5, width: 11, height: 25))
        ctx.restoreGState()

        // Secondary tiny specular dot
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.62))
        ctx.fillEllipse(in: CGRect(x: cx - rx * 0.55, y: cy + ry * 0.02, width: 5.5, height: 6.5))

        ctx.restoreGState() // End body clip

        // Crisp dark cartoon outline around balloon body
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.setStrokeColor(outlineColor)
        ctx.setLineWidth(2.0)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()

        return ctx.makeImage()
    }

    private static func makeBalloonBodyPath(cx: CGFloat, cy: CGFloat, rx: CGFloat, ry: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let top = CGPoint(x: cx, y: cy + ry)
        let right = CGPoint(x: cx + rx, y: cy + ry * 0.14)
        let bottom = CGPoint(x: cx, y: cy - ry)
        let left = CGPoint(x: cx - rx, y: cy + ry * 0.14)

        path.move(to: top)
        path.addCurve(
            to: right,
            control1: CGPoint(x: cx + rx * 0.62, y: cy + ry),
            control2: CGPoint(x: cx + rx, y: cy + ry * 0.62)
        )
        path.addCurve(
            to: bottom,
            control1: CGPoint(x: cx + rx, y: cy - ry * 0.40),
            control2: CGPoint(x: cx + rx * 0.36, y: cy - ry * 0.90)
        )
        path.addCurve(
            to: left,
            control1: CGPoint(x: cx - rx * 0.36, y: cy - ry * 0.90),
            control2: CGPoint(x: cx - rx, y: cy - ry * 0.40)
        )
        path.addCurve(
            to: top,
            control1: CGPoint(x: cx - rx, y: cy + ry * 0.62),
            control2: CGPoint(x: cx - rx * 0.62, y: cy + ry)
        )
        path.closeSubpath()
        return path
    }

    struct PlateRenderResult {
        let image: CGImage
        let plateSize: CGSize     // Logical size of the plaque body (used by physics/hit-testing)
        let imageSize: CGSize     // Full canvas size including shadow & eyelet margin
        let anchorPoint: CGPoint  // Normalized CALayer anchorPoint at the rope grommet
    }

    static func renderPlate(text: String, maxWidth: CGFloat, scale: CGFloat) -> PlateRenderResult? {
        let baseFont = NSFont.systemFont(ofSize: 15, weight: .bold)
        let font: NSFont
        if let desc = baseFont.fontDescriptor.withDesign(.rounded),
           let rounded = NSFont(descriptor: desc, size: 15) {
            font = rounded
        } else {
            font = baseFont
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail

        let textColor = NSColor(calibratedRed: 0.13, green: 0.11, blue: 0.16, alpha: 1.0)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor,
            .paragraphStyle: paragraph,
        ]

        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let measured = attrStr.size()
        let horizontalPad: CGFloat = 24
        let plateHeight: CGFloat = 42
        let clampedMax = max(160, maxWidth)
        let plateWidth = min(max(ceil(measured.width) + horizontalPad * 2, 108), clampedMax)
        let plateSize = CGSize(width: plateWidth, height: plateHeight)

        let padSide: CGFloat = 10
        let padBottom: CGFloat = 12
        let padTop: CGFloat = 12 // room for metallic eyelet ring
        let imageSize = CGSize(
            width: plateWidth + padSide * 2,
            height: plateHeight + padBottom + padTop
        )

        let pxW = Int(ceil(imageSize.width * scale))
        let pxH = Int(ceil(imageSize.height * scale))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.scaleBy(x: scale, y: scale)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        let bodyRect = CGRect(x: padSide, y: padBottom, width: plateWidth, height: plateHeight)
        let cornerRadius: CGFloat = 12
        let bodyPath = CGPath(
            roundedRect: bodyRect,
            cornerWidth: cornerRadius,
            cornerHeight: cornerRadius,
            transform: nil
        )

        let outlineColor = CGColor(red: 0.15, green: 0.12, blue: 0.17, alpha: 0.94)
        let shadowColor = CGColor(red: 0.08, green: 0.06, blue: 0.12, alpha: 0.28)
        let grommetCenter = CGPoint(x: imageSize.width * 0.5, y: bodyRect.maxY + 2)

        // Metallic eyelet ring at top-center
        ctx.saveGState()
        ctx.setFillColor(CGColor(red: 0.88, green: 0.72, blue: 0.30, alpha: 1))
        ctx.setStrokeColor(outlineColor)
        ctx.setLineWidth(1.8)
        let ringRect = CGRect(x: grommetCenter.x - 6, y: grommetCenter.y - 4, width: 12, height: 12)
        ctx.addEllipse(in: ringRect)
        ctx.drawPath(using: .fillStroke)
        ctx.setFillColor(CGColor(red: 0.22, green: 0.18, blue: 0.24, alpha: 0.85))
        ctx.fillEllipse(in: CGRect(x: grommetCenter.x - 2.3, y: grommetCenter.y - 0.3, width: 4.6, height: 4.6))
        ctx.restoreGState()

        // Drop shadow + base fill
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 8, color: shadowColor)
        ctx.setFillColor(CGColor(red: 0.995, green: 0.985, blue: 0.955, alpha: 1))
        ctx.addPath(bodyPath)
        ctx.fillPath()
        ctx.restoreGState()

        // Clipped 3D bevel + warm surface gradient
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.clip()

        let bgColors = [
            CGColor(red: 1.00, green: 0.995, blue: 0.975, alpha: 1),
            CGColor(red: 0.96, green: 0.935, blue: 0.88, alpha: 1),
        ] as CFArray
        if let grad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0, 1]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: bodyRect.midX, y: bodyRect.maxY),
                end: CGPoint(x: bodyRect.midX, y: bodyRect.minY),
                options: []
            )
        }

        // Bottom 3D lip/bevel
        ctx.setFillColor(CGColor(red: 0.86, green: 0.80, blue: 0.69, alpha: 1))
        ctx.fill(CGRect(x: bodyRect.minX, y: bodyRect.minY, width: bodyRect.width, height: 4.5))

        // Top subtle highlight stripe
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.75))
        ctx.fill(CGRect(x: bodyRect.minX + 4, y: bodyRect.maxY - 3, width: bodyRect.width - 8, height: 2))

        ctx.restoreGState()

        // Crisp dark cartoon outline
        ctx.saveGState()
        ctx.addPath(bodyPath)
        ctx.setStrokeColor(outlineColor)
        ctx.setLineWidth(2.0)
        ctx.strokePath()
        ctx.restoreGState()

        // Draw single-line text using NSGraphicsContext
        NSGraphicsContext.saveGraphicsState()
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.current = nsCtx
        let textHeight = ceil(measured.height)
        let textRect = CGRect(
            x: bodyRect.minX + horizontalPad * 0.7,
            y: bodyRect.minY + (bodyRect.height - textHeight) * 0.5 + 1.5,
            width: bodyRect.width - horizontalPad * 1.4,
            height: textHeight
        )
        attrStr.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()

        guard let image = ctx.makeImage() else { return nil }
        let anchorPoint = CGPoint(
            x: 0.5,
            y: grommetCenter.y / imageSize.height
        )
        return PlateRenderResult(
            image: image,
            plateSize: plateSize,
            imageSize: imageSize,
            anchorPoint: anchorPoint
        )
    }
}
