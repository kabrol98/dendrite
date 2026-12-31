import SwiftUI

/// The branching Dendrite mark, from Garden.
struct Logo: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 40, y: size.height / 44)
            let stems: [[CGPoint]] = [[.init(x: 20, y: 24), .init(x: 22, y: 6)], [.init(x: 22, y: 15), .init(x: 30, y: 9)],
                                      [.init(x: 13, y: 16), .init(x: 13, y: 7)], [.init(x: 20, y: 33), .init(x: 6, y: 25)]]
            var path = Path()
            path.move(to: .init(x: 19, y: 40)); path.addQuadCurve(to: .init(x: 8, y: 13), control: .init(x: 21, y: 17))
            path.move(to: .init(x: 20, y: 32)); path.addQuadCurve(to: .init(x: 34, y: 16), control: .init(x: 21, y: 24))
            for stem in stems { path.addLines(stem) }
            context.stroke(path, with: .color(Color(hex: 0x246552)), style: .init(lineWidth: 2, lineCap: .round))
            for (x, y) in [(7, 13), (13, 6), (22, 5), (31, 8), (35, 15), (5, 24)] {
                context.fill(Path(ellipseIn: CGRect(x: x - 2, y: y - 2, width: 4, height: 4)), with: .color(Color(hex: 0x246552)))
            }
        }
        .frame(width: 39, height: 43)
        .accessibilityHidden(true)
    }
}

/// Garden's botanical DNA illustration. Decorative only, never a scientific figure.
struct HeroArt: View {
    /// How far the left plant's leaves reach past the drawing's edge, and a little more.
    private static let inset = 18.0

    var body: some View {
        Canvas { context, size in
            // Fills the space like the design's "slice", but keeps the left side whole: only the card's own edges may cut the art.
            let scale = max(size.width / 420, size.height / 280)
            context.translateBy(x: Self.inset * scale, y: (size.height - 280 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.fill(Path(ellipseIn: CGRect(x: 97, y: 15, width: 250, height: 250)), with: .color(Color(hex: 0xF7F2D9).opacity(0.7)))

            var helix = context
            helix.translateBy(x: 210, y: 140); helix.rotate(by: .degrees(32)); helix.translateBy(x: -210, y: -140)
            for strand in 0..<2 {
                func x(_ y: Double) -> Double { 210 + 65 * sin(y / 34) * (strand == 1 ? 1 : -1) }
                let ys = stride(from: -110.0, to: 400, by: 2)
                if strand == 0 {
                    for y in stride(from: -110.0, to: 400, by: 10) {
                        helix.stroke(Path { $0.move(to: .init(x: x(y), y: y)); $0.addLine(to: .init(x: 420 - x(y), y: y)) },
                                     with: .color(Color(hex: 0x698E7A)), lineWidth: 2)
                        helix.fill(Path(ellipseIn: CGRect(x: x(y) - 4, y: y - 4, width: 8, height: 8)), with: .color(Color(hex: 0x235947)))
                    }
                }
                helix.stroke(Path { $0.addLines(ys.map { CGPoint(x: x($0), y: $0) }) },
                             with: .color(Color(hex: strand == 1 ? 0xC87746 : 0x245E4D)), lineWidth: 7)
            }

            for plant in 0..<2 {
                var stem = context
                stem.translateBy(x: plant == 1 ? 291 : 80, y: 315); stem.rotate(by: .degrees(plant == 1 ? 18 : -14))
                stem.stroke(Path { $0.move(to: .zero); $0.addQuadCurve(to: .init(x: 6, y: -226), control: .init(x: -12, y: -120)) },
                            with: .color(Color(hex: 0x336552)), lineWidth: 2)
                for i in 0..<11 {
                    var leaf = stem
                    leaf.translateBy(x: i < 7 ? -4 : 2, y: Double(-36 - 17 * i))
                    leaf.rotate(by: .degrees(Double((i % 2 == 1 ? 1 : -1) * (63 - i * 2))))
                    let s = 1 - Double(i) * 0.046
                    leaf.scaleBy(x: s, y: s)
                    leaf.fill(Path {
                        $0.move(to: .zero)
                        $0.addQuadCurve(to: .init(x: 0, y: -81), control: .init(x: -38, y: -34))
                        $0.addQuadCurve(to: .zero, control: .init(x: 33, y: -32))
                    }, with: .color(Color(hex: plant == 1 ? 0x477C62 : 0x78A28A)))
                    leaf.stroke(Path { $0.move(to: .zero); $0.addLine(to: .init(x: 0, y: -67)) }, with: .color(Color(hex: 0xC2D7B9)), lineWidth: 1)
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
