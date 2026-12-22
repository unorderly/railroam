import SwiftUI
import RailroamUI

/// The front car of the train from above, for the map.
struct TrainMarker: View {
    /// Degrees, 0 points up.
    let heading: Double
    var scale = 1.0

    var body: some View {
        Canvas { canvas, size in
            let w = size.width, h = size.height
            func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * w, y: y * h) }
            let edge = Color(white: 0.7), dark = Color(red: 0.13, green: 0.17, blue: 0.25), red = Color(red: 0.9, green: 0.12, blue: 0.16)
            let white = GraphicsContext.Shading.linearGradient(Gradient(colors: [edge, .white, .white, edge]), startPoint: at(0, 0), endPoint: at(1, 0))
            let end = 0.76

            // The bellows and the start of the next car make it a train and not a boat.
            canvas.fill(Path(CGRect(origin: at(0.16, end - 0.02), size: CGSize(width: 0.68 * w, height: 0.08 * h))), with: .color(dark))
            var next = canvas
            next.clip(to: Path(CGRect(origin: at(0, end + 0.035), size: CGSize(width: w, height: (1 - end - 0.035) * h))))
            next.fill(Path(roundedRect: CGRect(origin: at(0, end + 0.035), size: CGSize(width: w, height: h)), cornerRadius: 2), with: white)

            var body = Path()
            body.move(to: at(0.5, 0))
            body.addCurve(to: at(1, 0.27), control1: at(0.82, 0), control2: at(0.97, 0.1))
            body.addLine(to: at(1, end - 0.03))
            body.addQuadCurve(to: at(0.9, end), control: at(1, end))
            body.addLine(to: at(0.1, end))
            body.addQuadCurve(to: at(0, end - 0.03), control: at(0, end))
            body.addLine(to: at(0, 0.27))
            body.addCurve(to: at(0.5, 0), control1: at(0.03, 0.1), control2: at(0.18, 0))
            body.closeSubpath()
            canvas.fill(body, with: white)

            // The stripe runs along the sides and ends before the nose.
            for (x, top) in [(0.07, 0.2), (0.93, 0.2)] {
                for (y1, y2) in [(top, end - 0.02), (end + 0.05, 1.0)] {
                    var stripe = Path()
                    stripe.move(to: at(x, y1))
                    stripe.addLine(to: at(x, y2))
                    canvas.stroke(stripe, with: .color(red), lineWidth: 0.075 * w)
                }
            }

            var glass = Path()
            glass.move(to: at(0.17, 0.2))
            glass.addCurve(to: at(0.83, 0.2), control1: at(0.3, 0.07), control2: at(0.7, 0.07))
            glass.addLine(to: at(0.77, 0.27))
            glass.addQuadCurve(to: at(0.23, 0.27), control: at(0.5, 0.2))
            glass.closeSubpath()
            canvas.fill(glass, with: .color(dark))

            // On the roof: the cooling, and the arm that reaches for the wire.
            for (y, height) in [(0.34, 0.07), (0.66, 0.06), (0.88, 0.08)] {
                canvas.fill(Path(roundedRect: CGRect(origin: at(0.28, y), size: CGSize(width: 0.44 * w, height: height * h)), cornerRadius: 0.05 * w), with: .color(Color(white: 0.76)))
            }
            var arm = Path()
            arm.move(to: at(0.5, 0.62))
            arm.addLine(to: at(0.5, 0.49))
            arm.move(to: at(0.24, 0.49))
            arm.addLine(to: at(0.76, 0.49))
            canvas.stroke(arm, with: .color(dark), style: StrokeStyle(lineWidth: 0.075 * w, lineCap: .round))
        }
        .frame(width: 17 * scale, height: 60 * scale)
        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        .rotationEffect(.degrees(heading))
        // Turned, it needs as much room to the sides.
        .frame(width: 64 * scale, height: 64 * scale)
        .accessibilityElement()
        .accessibilityLabel("Your train")
    }
}
