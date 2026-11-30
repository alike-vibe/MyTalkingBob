import UIKit

/// Vector animated character inspired by My Talking Ben's study room.
final class BobCharacterView: UIView {
    private var state: BobState = .idle
    private var audioLevel: CGFloat = 0.0
    private var pulsePhase: CGFloat = 0.0
    private var displayLink: CADisplayLink?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        isOpaque = false
    }

    deinit {
        displayLink?.invalidate()
    }

    func setState(_ newState: BobState) {
        state = newState
        if newState == .idle {
            displayLink?.invalidate()
            displayLink = nil
            audioLevel = 0
            setNeedsDisplay()
        } else if displayLink == nil {
            let link = CADisplayLink(target: self, selector: #selector(onTick))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        setNeedsDisplay()
    }

    func updateAudioLevel(db: Float) {
        let normalized = max(0.0, min(1.0, CGFloat((db + 55.0) / 45.0)))
        audioLevel = normalized
        setNeedsDisplay()
    }

    @objc private func onTick() {
        pulsePhase += 0.08
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let w = rect.width
        let h = rect.height
        let cx = w * 0.5
        let cy = h * 0.52

        // Study room warm lamp halo
        let haloRadius = min(w, h) * 0.44
        let haloColor: UIColor
        switch state {
        case .idle: haloColor = UIColor(red: 0.96, green: 0.85, blue: 0.62, alpha: 0.25)
        case .listening: haloColor = UIColor(red: 0.25, green: 0.82, blue: 0.48, alpha: 0.30 + audioLevel * 0.25)
        case .thinking: haloColor = UIColor(red: 0.95, green: 0.72, blue: 0.22, alpha: 0.30)
        case .calling: haloColor = UIColor(red: 0.22, green: 0.62, blue: 0.98, alpha: 0.36)
        case .speaking: haloColor = UIColor(red: 0.42, green: 0.88, blue: 0.56, alpha: 0.32)
        }
        ctx.setFillColor(haloColor.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - haloRadius, y: cy - haloRadius, width: haloRadius * 2, height: haloRadius * 2))

        // Sound waves when listening or calling
        if state == .listening || state == .calling {
            let ringGrow = (sin(pulsePhase * 2.0) + 1.0) * 0.5
            let ringR = haloRadius * (0.85 + ringGrow * 0.20 + audioLevel * 0.12)
            ctx.setStrokeColor(haloColor.withAlphaComponent(0.75).cgColor)
            ctx.setLineWidth(3.0)
            ctx.strokeEllipse(in: CGRect(x: cx - ringR, y: cy - ringR, width: ringR * 2, height: ringR * 2))
        }

        let headR = min(w, h) * 0.27
        let headRect = CGRect(x: cx - headR, y: cy - headR * 1.05, width: headR * 2, height: headR * 1.95)

        // Lab coat shoulders
        let bodyRect = CGRect(x: cx - headR * 1.25, y: cy + headR * 0.72, width: headR * 2.5, height: headR * 1.1)
        ctx.setFillColor(UIColor(red: 0.95, green: 0.96, blue: 0.98, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: bodyRect)

        // Tie
        ctx.setFillColor(UIColor(red: 0.78, green: 0.18, blue: 0.18, alpha: 1.0).cgColor)
        let tiePath = UIBezierPath()
        tiePath.move(to: CGPoint(x: cx, y: cy + headR * 0.82))
        tiePath.addLine(to: CGPoint(x: cx - 10, y: cy + headR * 1.25))
        tiePath.addLine(to: CGPoint(x: cx, y: cy + headR * 1.38))
        tiePath.addLine(to: CGPoint(x: cx + 10, y: cy + headR * 1.25))
        tiePath.close()
        ctx.addPath(tiePath.cgPath)
        ctx.fillPath()

        // Floppy dog ears (perked up when listening)
        let earTilt: CGFloat = (state == .listening) ? -0.18 : 0.05
        drawEar(ctx: ctx, center: CGPoint(x: cx - headR * 1.05, y: cy - headR * 0.10), size: CGSize(width: headR * 0.55, height: headR * 1.05), angle: 0.28 + earTilt)
        drawEar(ctx: ctx, center: CGPoint(x: cx + headR * 1.05, y: cy - headR * 0.10), size: CGSize(width: headR * 0.55, height: headR * 1.05), angle: -0.28 - earTilt)

        // Brown fur head
        ctx.setFillColor(UIColor(red: 0.52, green: 0.34, blue: 0.21, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: headRect)

        // Muzzle
        let muzzleRect = CGRect(x: cx - headR * 0.56, y: cy + headR * 0.02, width: headR * 1.12, height: headR * 0.76)
        ctx.setFillColor(UIColor(red: 0.78, green: 0.62, blue: 0.46, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: muzzleRect)

        // Eyes + scientist glasses
        let eyeY = cy - headR * 0.28
        let eyeOffset = headR * 0.34
        let eyeR = headR * 0.18
        for sign in [-1.0, 1.0] {
            let ex = cx + CGFloat(sign) * eyeOffset
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: ex - eyeR, y: eyeY - eyeR, width: eyeR * 2, height: eyeR * 2))

            let pupilShift: CGFloat = (state == .thinking) ? sin(pulsePhase * 1.4) * 3.0 : 0.0
            let pupilR = eyeR * 0.48
            ctx.setFillColor(UIColor(red: 0.10, green: 0.10, blue: 0.12, alpha: 1.0).cgColor)
            ctx.fillEllipse(in: CGRect(x: ex - pupilR + pupilShift, y: eyeY - pupilR, width: pupilR * 2, height: pupilR * 2))

            // Glasses rim
            ctx.setStrokeColor(UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1.0).cgColor)
            ctx.setLineWidth(2.6)
            ctx.strokeEllipse(in: CGRect(x: ex - eyeR * 1.18, y: eyeY - eyeR * 1.18, width: eyeR * 2.36, height: eyeR * 2.36))
        }
        // Glasses bridge
        ctx.beginPath()
        ctx.move(to: CGPoint(x: cx - eyeOffset + eyeR * 1.18, y: eyeY))
        ctx.addLine(to: CGPoint(x: cx + eyeOffset - eyeR * 1.18, y: eyeY))
        ctx.strokePath()

        // Nose
        let noseW = headR * 0.34
        let noseH = headR * 0.22
        ctx.setFillColor(UIColor(red: 0.12, green: 0.10, blue: 0.10, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - noseW * 0.5, y: cy + headR * 0.06, width: noseW, height: noseH))

        // Mouth (animated when speaking)
        let mouthOpen: CGFloat
        if state == .speaking {
            mouthOpen = 6.0 + abs(sin(pulsePhase * 3.5)) * 12.0
        } else if state == .listening {
            mouthOpen = 4.0 + audioLevel * 6.0
        } else {
            mouthOpen = 2.5
        }
        ctx.setFillColor(UIColor(red: 0.25, green: 0.08, blue: 0.08, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - headR * 0.24, y: cy + headR * 0.42, width: headR * 0.48, height: mouthOpen))

        // Retro desk phone icon on the right when calling
        if state == .calling || state == .speaking {
            let shake = (state == .calling) ? sin(pulsePhase * 8.0) * 3.0 : 0.0
            let phoneRect = CGRect(x: cx + headR * 1.05 + shake, y: cy + headR * 0.35, width: 32, height: 22)
            ctx.setFillColor(UIColor(red: 0.16, green: 0.68, blue: 0.36, alpha: 1.0).cgColor)
            let phonePath = UIBezierPath(roundedRect: phoneRect, cornerRadius: 6)
            ctx.addPath(phonePath.cgPath)
            ctx.fillPath()
        }
    }

    private func drawEar(ctx: CGContext, center: CGPoint, size: CGSize, angle: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: angle)
        ctx.setFillColor(UIColor(red: 0.36, green: 0.22, blue: 0.12, alpha: 1.0).cgColor)
        ctx.fillEllipse(in: CGRect(x: -size.width * 0.5, y: -size.height * 0.5, width: size.width, height: size.height))
        ctx.restoreGState()
    }
}
