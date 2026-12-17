import SwiftUI
import AVFoundation

// MARK: - Camera preview

struct CameraPreviewView: UIViewRepresentable {
    let session: AVCaptureSession
    var onTap: (CGPoint, CGPoint) -> Void

    func makeUIView(context: Context) -> PreviewUIView {
        let v = PreviewUIView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        v.onTap = onTap
        return v
    }

    func updateUIView(_ uiView: PreviewUIView, context: Context) {
        uiView.onTap = onTap
    }

    final class PreviewUIView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        // Safe: layerClass above guarantees the backing layer is an AVCaptureVideoPreviewLayer.
        var previewLayer: AVCaptureVideoPreviewLayer {
            guard let preview = layer as? AVCaptureVideoPreviewLayer else {
                preconditionFailure("Expected AVCaptureVideoPreviewLayer backing layer")
            }
            return preview
        }
        var onTap: ((CGPoint, CGPoint) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))))
            backgroundColor = .black
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let c = previewLayer.connection, c.isVideoRotationAngleSupported(90) {
                c.videoRotationAngle = 90
            }
        }

        @objc private func handleTap(_ g: UITapGestureRecognizer) {
            let p = g.location(in: self)
            let devicePoint = previewLayer.captureDevicePointConverted(fromLayerPoint: p)
            onTap?(devicePoint, p)
        }
    }
}

// MARK: - Alignment silhouettes

/// Normalized shoe outline paths (x, y in 0...1 of the outline's bounding box).
enum ShoeOutline {
    /// Top / outsole outline, toe at top.
    static func topDown(in rect: CGRect) -> Path {
        let prof: [(CGFloat, CGFloat)] = [(0.00, 0.20), (0.05, 0.30), (0.15, 0.36), (0.30, 0.37), (0.45, 0.34),
                                          (0.60, 0.30), (0.72, 0.285), (0.85, 0.29), (0.95, 0.27), (1.00, 0.20)]
        func hw(_ t: CGFloat) -> CGFloat {
            for i in 0..<(prof.count - 1) {
                let (t0, w0) = prof[i]; let (t1, w1) = prof[i + 1]
                if t >= t0 && t <= t1 {
                    let u = (t - t0) / (t1 - t0)
                    let s = (1 - cos(u * .pi)) / 2
                    return w0 + (w1 - w0) * s
                }
            }
            return prof.last?.1 ?? 0
        }
        var right: [CGPoint] = []
        var left: [CGPoint] = []
        for i in 0...80 {
            let t = CGFloat(i) / 80
            let y = rect.minY + rect.height * t
            right.append(CGPoint(x: rect.midX + hw(t) * rect.width, y: y))
            left.append(CGPoint(x: rect.midX - hw(t) * rect.width, y: y))
        }
        var p = Path()
        p.move(to: right[0])
        p.addCurve(to: right[0], control1: CGPoint(x: rect.midX + rect.width * 0.12, y: rect.minY - rect.height * 0.015),
                   control2: CGPoint(x: rect.midX - rect.width * 0.12, y: rect.minY - rect.height * 0.015))
        for pt in right { p.addLine(to: pt) }
        if let last = right.last {
            p.addQuadCurve(to: CGPoint(x: last.x - rect.width * 0.40, y: last.y),
                           control: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.03))
        }
        for pt in left.reversed() { p.addLine(to: pt) }
        p.closeSubpath()
        return p
    }

    static func topDetails(in rect: CGRect) -> Path {
        var p = Path()
        // collar opening
        p.addEllipse(in: CGRect(x: rect.midX - rect.width * 0.14, y: rect.minY + rect.height * 0.60,
                                width: rect.width * 0.28, height: rect.height * 0.19))
        // laces
        for i in 0..<5 {
            let y = rect.minY + rect.height * (0.28 + CGFloat(i) * 0.055)
            p.move(to: CGPoint(x: rect.midX - rect.width * 0.10, y: y))
            p.addLine(to: CGPoint(x: rect.midX + rect.width * 0.10, y: y + rect.height * 0.03))
            p.move(to: CGPoint(x: rect.midX + rect.width * 0.10, y: y))
            p.addLine(to: CGPoint(x: rect.midX - rect.width * 0.10, y: y + rect.height * 0.03))
        }
        return p
    }

    static func outsoleDetails(in rect: CGRect) -> Path {
        var p = Path()
        // tread rows
        for i in 0..<9 {
            let y = rect.minY + rect.height * (0.14 + CGFloat(i) * 0.085)
            let inset = rect.width * (i < 2 || i > 7 ? 0.24 : 0.18)
            p.move(to: CGPoint(x: rect.minX + inset, y: y))
            p.addLine(to: CGPoint(x: rect.maxX - inset, y: y))
        }
        // heel boundary
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.22, y: rect.minY + rect.height * 0.74))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - rect.width * 0.22, y: rect.minY + rect.height * 0.74),
                       control: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.70))
        return p
    }

    /// Back / heel view outline.
    static func heel(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        p.move(to: CGPoint(x: rect.minX + w * 0.20, y: rect.minY + h * 0.14))
        p.addQuadCurve(to: CGPoint(x: rect.minX + w * 0.80, y: rect.minY + h * 0.14),
                       control: CGPoint(x: rect.midX, y: rect.minY - h * 0.02))
        p.addCurve(to: CGPoint(x: rect.minX + w * 0.94, y: rect.minY + h * 0.80),
                   control1: CGPoint(x: rect.minX + w * 0.86, y: rect.minY + h * 0.40),
                   control2: CGPoint(x: rect.minX + w * 0.94, y: rect.minY + h * 0.60))
        p.addQuadCurve(to: CGPoint(x: rect.minX + w * 0.86, y: rect.maxY),
                       control: CGPoint(x: rect.minX + w * 0.96, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.14, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + w * 0.06, y: rect.minY + h * 0.80),
                       control: CGPoint(x: rect.minX + w * 0.04, y: rect.maxY))
        p.addCurve(to: CGPoint(x: rect.minX + w * 0.20, y: rect.minY + h * 0.14),
                   control1: CGPoint(x: rect.minX + w * 0.06, y: rect.minY + h * 0.60),
                   control2: CGPoint(x: rect.minX + w * 0.14, y: rect.minY + h * 0.40))
        p.closeSubpath()
        return p
    }

    static func heelDetails(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width, h = rect.height
        // collar opening
        p.move(to: CGPoint(x: rect.minX + w * 0.30, y: rect.minY + h * 0.15))
        p.addQuadCurve(to: CGPoint(x: rect.minX + w * 0.70, y: rect.minY + h * 0.15),
                       control: CGPoint(x: rect.midX, y: rect.minY + h * 0.30))
        // midsole line
        p.move(to: CGPoint(x: rect.minX + w * 0.05, y: rect.minY + h * 0.80))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.95, y: rect.minY + h * 0.80))
        // outsole line
        p.move(to: CGPoint(x: rect.minX + w * 0.07, y: rect.minY + h * 0.92))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.93, y: rect.minY + h * 0.92))
        // vertical center guide
        p.move(to: CGPoint(x: rect.midX, y: rect.minY + h * 0.34))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.minY + h * 0.76))
        return p
    }
}

/// Dimmed surround with a translucent shoe silhouette for the current angle.
struct AlignmentSilhouetteOverlay: View {
    var angle: ShoeAngle
    var side: ShoeSide
    var aligned: Bool

    var body: some View {
        GeometryReader { geo in
            // Keep the outline clear of the level indicator (top) and guidance caption (bottom).
            let topInset: CGFloat = 84
            let bottomInset: CGFloat = 78
            let avail = CGSize(width: geo.size.width, height: max(100, geo.size.height - topInset - bottomInset))
            let box = outlineRect(in: avail).offsetBy(dx: 0, dy: topInset)
            let stroke = aligned ? Color(red: 0.35, green: 0.95, blue: 0.65) : Color.white
            ZStack {
                Path { p in
                    p.addRect(CGRect(origin: .zero, size: geo.size))
                    p.addPath(outline(in: box))
                }
                .fill(Color.black.opacity(0.38), style: FillStyle(eoFill: true))

                outline(in: box)
                    .fill(stroke.opacity(0.10))
                outline(in: box)
                    .stroke(stroke.opacity(0.9), style: StrokeStyle(lineWidth: 3, dash: [12, 8]))
                details(in: box)
                    .stroke(stroke.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [4, 5]))

                cornerBrackets(in: box.insetBy(dx: -14, dy: -14))
                    .stroke(stroke.opacity(0.8), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            .animation(.easeInOut(duration: 0.25), value: aligned)
        }
        .allowsHitTesting(false)
    }

    private func outlineRect(in size: CGSize) -> CGRect {
        switch angle {
        case .top, .bottom:
            let h = size.height * 0.74
            let w = min(size.width * 0.70, h * 0.62)
            return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
        case .back:
            let w = size.width * 0.66
            let h = min(size.height * 0.62, w * 1.2)
            return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
        }
    }

    private func outline(in rect: CGRect) -> Path {
        var path = angle == .back ? ShoeOutline.heel(in: rect) : ShoeOutline.topDown(in: rect)
        if side == .left && angle != .back {
            path = path.applying(CGAffineTransform(translationX: -rect.midX, y: 0)
                .concatenating(CGAffineTransform(scaleX: -1, y: 1))
                .concatenating(CGAffineTransform(translationX: rect.midX, y: 0)))
        }
        return path
    }

    private func details(in rect: CGRect) -> Path {
        switch angle {
        case .top: return ShoeOutline.topDetails(in: rect)
        case .bottom: return ShoeOutline.outsoleDetails(in: rect)
        case .back: return ShoeOutline.heelDetails(in: rect)
        }
    }

    private func cornerBrackets(in r: CGRect) -> Path {
        var p = Path()
        let l: CGFloat = 26
        p.move(to: CGPoint(x: r.minX, y: r.minY + l)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}

// MARK: - Level indicator

struct LevelIndicatorView: View {
    var monitor: MotionLevelMonitor

    var body: some View {
        let color: Color = monitor.isLevel ? Theme.pass : Color.white
        HStack(spacing: 10) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.6), lineWidth: 1.5)
                Circle().stroke(Color.white.opacity(0.35), lineWidth: 1).padding(12)
                Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1)
                Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1)
                Circle()
                    .fill(monitor.isLevel ? Theme.pass : Color.yellow)
                    .frame(width: 14, height: 14)
                    .offset(x: monitor.bubbleX * 20, y: monitor.bubbleY * 20)
                    .animation(.linear(duration: 0.08), value: monitor.bubbleX)
            }
            .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: monitor.isLevel ? "checkmark.circle.fill" : "level")
                    Text(monitor.isAvailable ? (monitor.isLevel ? "Level" : "Tilt \(Int(monitor.tiltDegrees.rounded()))°") : "Level unavailable")
                        .monospacedDigit()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(monitor.isLevel ? Color(red: 0.45, green: 1.0, blue: 0.7) : .white)
                Text(monitor.targetPose.instruction)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(color.opacity(monitor.isLevel ? 0.8 : 0.15), lineWidth: 1.5))
    }
}

// MARK: - Step progress

struct StepProgressBar: View {
    var current: ShoeAngle
    var completed: Set<ShoeAngle>

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ShoeAngle.allCases) { angle in
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(completed.contains(angle) ? Theme.pass : (angle == current ? Color.white : Color.white.opacity(0.25)))
                                .frame(width: 22, height: 22)
                            if completed.contains(angle) {
                                Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(.white)
                            } else {
                                Text("\(angle.stepNumber)").font(.caption2.weight(.bold))
                                    .foregroundStyle(angle == current ? Color.black : Color.white)
                            }
                        }
                        Text(angle.shortTitle)
                            .font(.caption.weight(angle == current ? .bold : .medium))
                            .foregroundStyle(angle == current ? .white : .white.opacity(0.7))
                        Spacer(minLength: 0)
                    }
                    Capsule()
                        .fill(completed.contains(angle) ? Theme.pass : (angle == current ? Color.white : Color.white.opacity(0.25)))
                        .frame(height: 4)
                }
            }
        }
    }
}
