//
//  GyreFieldView.swift
//  GimbleGyreExtension
//
//  Live picture of the speaker layout and where each input channel currently is.
//

import SwiftUI

/// Keeps a short trail of recent positions per source. A reference type so the
/// Canvas can update it while drawing without triggering view updates.
final class GyreTrail {
    private(set) var points: [[CGPoint]] = []
    private let length = 36

    func push(_ positions: [CGPoint]) {
        if points.count != positions.count { points = Array(repeating: [], count: positions.count) }
        for (i, p) in positions.enumerated() {
            points[i].append(p)
            if points[i].count > length { points[i].removeFirst(points[i].count - length) }
        }
    }
}

struct GyreFieldView: View {
    let snapshot: () -> GyreDisplaySnapshot
    @State private var trail = GyreTrail()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { _ in
            let snap = snapshot()
            Canvas { context, size in
                draw(snap, in: &context, size: size)
            }
            .overlay(alignment: .bottom) {
                Text(caption(for: snap))
                    .font(.caption2)
                    .foregroundStyle(GyreTheme.dim)
                    .padding(.bottom, 6)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func caption(for snap: GyreDisplaySnapshot) -> String {
        let outCount = snap.speakers.count
        let input = snap.inputIsField ? "\(snap.inputChannelCount)-ch field" : (snap.inputIsStereo ? "Stereo" : "Mono")
        let output = outCount == 1 ? "Mono" : (outCount == 2 ? "Stereo" : "\(outCount)-ch")
        return "\(input) → \(output)"
    }

    private func draw(_ snap: GyreDisplaySnapshot, in context: inout GraphicsContext, size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) * 0.40

        func screen(_ x: Float, _ y: Float) -> CGPoint {
            CGPoint(x: center.x + CGFloat(x) * radius, y: center.y - CGFloat(y) * radius)
        }

        // Room
        let ring = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.fill(ring, with: .color(GyreTheme.panel))
        context.stroke(ring, with: .color(GyreTheme.line), lineWidth: 1)
        var cross = Path()
        cross.move(to: CGPoint(x: center.x - radius, y: center.y)); cross.addLine(to: CGPoint(x: center.x + radius, y: center.y))
        cross.move(to: CGPoint(x: center.x, y: center.y - radius)); cross.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        context.stroke(cross, with: .color(GyreTheme.line.opacity(0.5)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))

        // Listener
        let head = Path(ellipseIn: CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14))
        context.stroke(head, with: .color(GyreTheme.dim), lineWidth: 1.5)
        var nose = Path()
        nose.move(to: CGPoint(x: center.x - 4, y: center.y - 6)); nose.addLine(to: CGPoint(x: center.x, y: center.y - 11)); nose.addLine(to: CGPoint(x: center.x + 4, y: center.y - 6))
        context.stroke(nose, with: .color(GyreTheme.dim), lineWidth: 1.5)

        // Stereo / frontal output: the sound can only move along the front, show that line.
        if snap.frontalOnly {
            let y = Float(0.55)
            var track = Path()
            track.move(to: screen(-1, y)); track.addLine(to: screen(1, y))
            context.stroke(track, with: .color(GyreTheme.accent.opacity(0.35)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }

        // Speakers
        for speaker in snap.speakers where !speaker.isLFE {
            let elevated = speaker.elevation >= 1
            let r: Float = elevated ? 0.62 : 1.0
            let a = speaker.azimuth * .pi / 180
            let p = screen(sin(a) * r, cos(a) * r)
            let box = CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18)
            let shape = Path(roundedRect: box, cornerRadius: 4)
            if elevated {
                context.stroke(shape, with: .color(GyreTheme.speaker), lineWidth: 1.5)
            } else {
                context.fill(shape, with: .color(GyreTheme.speaker))
            }
            let labelOffset: CGFloat = elevated ? 0 : 20
            let lp = CGPoint(x: p.x + CGFloat(sin(a)) * labelOffset, y: p.y - CGFloat(cos(a)) * labelOffset)
            context.draw(Text(speaker.name).font(.system(size: 9, weight: .semibold)).foregroundStyle(elevated ? GyreTheme.speaker : GyreTheme.text),
                         at: elevated ? CGPoint(x: p.x, y: p.y + 16) : lp)
        }
        if snap.speakers.contains(where: { $0.isLFE }) {
            context.draw(Text("LFE ⟶ LFE").font(.system(size: 9)).foregroundStyle(GyreTheme.dim),
                         at: CGPoint(x: center.x + radius - 10, y: center.y + radius + 4))
        }

        if snap.sources.isEmpty {
            context.draw(Text("Waiting for audio…").font(.system(size: 11)).foregroundStyle(GyreTheme.dim),
                         at: CGPoint(x: center.x, y: center.y + 28))
        }

        // Sources + trails
        let positions: [CGPoint] = snap.sources.map { source in
            snap.frontalOnly ? screen(source.x, 0.55) : screen(source.x, source.y)
        }
        trail.push(positions)

        for (i, points) in trail.points.enumerated() where points.count > 1 {
            let color = GyreTheme.sourceColor(i)
            for j in 1..<points.count {
                var seg = Path()
                seg.move(to: points[j - 1]); seg.addLine(to: points[j])
                let alpha = Double(j) / Double(points.count)
                context.stroke(seg, with: .color(color.opacity(alpha * 0.6)), style: StrokeStyle(lineWidth: 3 * alpha, lineCap: .round))
            }
        }

        for (i, source) in snap.sources.enumerated() {
            let p = positions[i]
            let color = GyreTheme.sourceColor(i)
            let glow = Path(ellipseIn: CGRect(x: p.x - 13, y: p.y - 13, width: 26, height: 26))
            context.fill(glow, with: .color(color.opacity(0.25)))
            let dot = Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
            context.fill(dot, with: .color(color))
            if snap.sources.count > 1 {
                context.draw(Text(source.name).font(.system(size: 8, weight: .bold)).foregroundStyle(.black), at: p)
            }
        }
    }
}
