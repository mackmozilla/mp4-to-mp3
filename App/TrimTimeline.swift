import SwiftUI

/// A playback scrubber. In clip mode it adds two draggable trim handles.
struct TrimTimeline: View {
    var duration: Double
    var current: Double
    @Binding var start: Double
    @Binding var end: Double
    var showsHandles: Bool
    var onScrub: (Double) -> Void

    @State private var drag: DragTarget?

    private enum DragTarget {
        case start
        case end
        case playhead
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let inset = CGFloat(14)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.secondary.opacity(0.28))
                    .frame(height: 6)
                    .padding(.horizontal, inset)
                if showsHandles {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(4, x(end, width: width, inset: inset) - x(start, width: width, inset: inset)), height: 6)
                        .offset(x: x(start, width: width, inset: inset))
                } else {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(4, x(current, width: width, inset: inset) - inset), height: 6)
                        .offset(x: inset)
                }
                playhead(width: width, height: height, inset: inset)
                if showsHandles {
                    handle(time: start, width: width, height: height, inset: inset)
                    handle(time: end, width: width, height: height, inset: inset)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let time = time(at: value.location.x, width: width, inset: inset)
                        if drag == nil {
                            drag = pick(at: value.location.x, width: width, inset: inset)
                        }
                        apply(drag, time: time)
                    }
                    .onEnded { _ in
                        drag = nil
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(showsHandles ? "Clip start and end" : "Playback position")
            .accessibilityValue(showsHandles
                ? "\(TimeCode.format(start)) to \(TimeCode.format(end))"
                : TimeCode.format(current))
        }
        .frame(height: 44)
    }

    private func playhead(width: CGFloat, height: CGFloat, inset: CGFloat) -> some View {
        Rectangle()
            .fill(Color.primary)
            .frame(width: 2, height: 32)
            .position(x: x(current, width: width, inset: inset), y: height / 2)
            .allowsHitTesting(false)
    }

    private func handle(time: Double, width: CGFloat, height: CGFloat, inset: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(Color.white)
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
            )
            .overlay(
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 2, height: 12)
            )
            .frame(width: 16, height: 30)
            .shadow(color: Color.black.opacity(0.22), radius: 2, y: 1)
            .position(x: x(time, width: width, inset: inset), y: height / 2)
            .allowsHitTesting(false)
    }

    private func x(_ time: Double, width: CGFloat, inset: CGFloat) -> CGFloat {
        guard duration > 0 else { return inset }
        let usable = max(1, width - inset * 2)
        let fraction = min(1, max(0, time / duration))
        return inset + CGFloat(fraction) * usable
    }

    private func time(at location: CGFloat, width: CGFloat, inset: CGFloat) -> Double {
        guard duration > 0 else { return 0 }
        let usable = max(1, width - inset * 2)
        let fraction = min(1, max(0, (location - inset) / usable))
        return Double(fraction) * duration
    }

    private func pick(at location: CGFloat, width: CGFloat, inset: CGFloat) -> DragTarget {
        guard showsHandles else { return .playhead }
        let startDistance = abs(location - x(start, width: width, inset: inset))
        let endDistance = abs(location - x(end, width: width, inset: inset))
        if min(startDistance, endDistance) <= 18 {
            return startDistance <= endDistance ? .start : .end
        }
        return .playhead
    }

    private func apply(_ target: DragTarget?, time: Double) {
        switch target {
        case .start:
            start = time
            onScrub(start)
        case .end:
            end = time
            onScrub(end)
        case .playhead, .none:
            onScrub(min(max(0, time), max(duration, 0)))
        }
    }
}
