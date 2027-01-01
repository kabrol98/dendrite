import DendriteCore
import SwiftUI

/// Draws a molecule from its verified coordinates. Never mirrored, because that would change its stereochemistry.
struct MoleculeView: View {
    let structure: MolecularStructure
    /// Describes the drawing without naming what it shows.
    let label: String
    /// Every drawing uses one scale, so chain lengths can be compared. Only one that doesn't fit is drawn smaller.
    var maximumBond = 46.0
    /// Draws what is highlighted with heavier lines too, so it doesn't rest on color alone.
    var emphasizes = false
    /// Grows with the text around it, up to two and a half times the size. It still shrinks to fit.
    @ScaledMetric(relativeTo: .body) private var textScale = 1.0
    @State private var isZoomed = false

    static func bond(_ maximum: Double, textScale: Double) -> Double { maximum * min(2.5, max(1, textScale)) }

    var body: some View {
        Button { isZoomed = true } label: { MoleculeCanvas(structure: structure, maximumBond: Self.bond(maximumBond, textScale: textScale), emphasizes: emphasizes) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityHint("Opens a larger view")
            .sheet(isPresented: $isZoomed) { ZoomedMolecule(structure: structure, label: label, emphasizes: emphasizes).closesWithEscape() }
    }
}

private struct ZoomedMolecule: View {
    let structure: MolecularStructure
    let label: String
    let emphasizes: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = 1.0
    @GestureState private var pinch = 1.0

    var body: some View {
        NavigationStack {
            GeometryReader { space in
                ScrollView([.horizontal, .vertical]) {
                    MoleculeCanvas(structure: structure, maximumBond: 120, emphasizes: emphasizes)
                        .frame(width: space.size.width * scale, height: space.size.height * scale)
                }
                // Zooming keeps the middle of the drawing in view.
                .defaultScrollAnchor(.center)
            }
            .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { zoom = min(4, max(1, zoom * $0.magnification)) })
            .background(Color.paper)
            .accessibilityElement().accessibilityLabel(label)
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button("Zoom out", systemImage: "minus.magnifyingglass") { zoom = max(1, zoom / 1.5) }.disabled(zoom <= 1)
                    Button("Zoom in", systemImage: "plus.magnifyingglass") { zoom = min(4, zoom * 1.5) }.disabled(zoom >= 4)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
    private var scale: Double { min(4, max(1, zoom * pinch)) }
}

struct MoleculeCanvas: View {
    let structure: MolecularStructure
    let maximumBond: Double
    var emphasizes = false

    /// The smallest writing, in points. In a large molecule the atoms' names shrink less than its bonds.
    static let minimumText = 13.0
    static func textSize(bond: Double) -> Double { max(bond * 0.4, min(minimumText, bond * 0.62)) }
    /// How far to each side of the bond's middle its lines are, in line widths.
    static func lines(order: Int) -> [Double] {
        switch order {
        case 2: [-1, 1]
        case 3: [-2.1, 0, 2.1]
        default: [0]
        }
    }

    /// Room for atom labels, in bond lengths.
    private static let margin = CGSize(width: 0.95, height: 0.65)

    private var box: CGRect {
        let xs = structure.atoms.map(\.x), ys = structure.atoms.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            .insetBy(dx: -Self.margin.width, dy: -Self.margin.height)
    }

    var body: some View {
        Canvas { context, size in draw(&context, size) }
            .aspectRatio(box.width / box.height, contentMode: .fit)
            .frame(maxWidth: box.width * maximumBond, maxHeight: box.height * maximumBond)
            .environment(\.layoutDirection, .leftToRight)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let box = box
        let bond = min(size.width / box.width, size.height / box.height)
        let origin = CGPoint(x: (size.width - box.width * bond) / 2 - box.minX * bond, y: (size.height - box.height * bond) / 2 - box.minY * bond)
        let points = structure.atoms.map { CGPoint(x: origin.x + $0.x * bond, y: origin.y + $0.y * bond) }
        // Short of written atoms, which take more of a small drawing.
        let gap = Self.textSize(bond: bond) * 0.675

        for item in structure.bonds {
            let color = item.sideChain ? Color.sideChain : .molecule
            let line = StrokeStyle(lineWidth: max(1.6, bond * 0.055) * (emphasizes && item.sideChain ? 1.35 : 1), lineCap: .round, lineJoin: .round)
            var (a, b) = (points[item.from], points[item.to])
            let length = hypot(b.x - a.x, b.y - a.y)
            let along = CGVector(dx: (b.x - a.x) / length, dy: (b.y - a.y) / length)
            let across = CGVector(dx: -along.dy, dy: along.dx)
            if structure.atoms[item.from].element != "C" { a = a + along * gap }
            if structure.atoms[item.to].element != "C" { b = b - along * gap }

            switch item.stereo {
            case .wedge:
                let half = across * (bond * 0.11)
                context.fill(Path { $0.addLines([a, b + half, b - half]); $0.closeSubpath() }, with: .color(color))
            case .hash:
                for step in 1...6 {
                    let t = Double(step) / 6
                    let center = a + CGVector(dx: (b.x - a.x) * t, dy: (b.y - a.y) * t)
                    let half = across * (bond * 0.11 * t)
                    context.stroke(Path { $0.move(to: center + half); $0.addLine(to: center - half) }, with: .color(color), style: line)
                }
            case nil:
                for offset in Self.lines(order: item.order) {
                    let shift = across * (offset * bond * 0.055)
                    context.stroke(Path { $0.move(to: a + shift); $0.addLine(to: b + shift) }, with: .color(color), style: line)
                }
            }
        }
        for (index, atom) in structure.atoms.enumerated() where atom.element != "C" {
            label(atom, index, at: points[index], bond, &context)
        }
    }

    /// The element sits exactly on its atom. Hydrogens and charge go on the side away from the bonds.
    private func label(_ atom: MolecularStructure.Atom, _ index: Int, at point: CGPoint, _ bond: Double, _ context: inout GraphicsContext) {
        let color = atom.sideChain ? Color.sideChain : .molecule
        let size = Self.textSize(bond: bond)
        func text(_ string: String, _ scale: Double = 1) -> GraphicsContext.ResolvedText {
            context.resolve(Text(verbatim: string).font(.custom("Arial", fixedSize: size * scale)).foregroundStyle(color))
        }
        let neighbors = structure.bonds.compactMap { $0.from == index ? $0.to : $0.to == index ? $0.from : nil }
        let bondsRight = neighbors.contains { structure.atoms[$0].x > atom.x + 0.3 }
        let bondsLeft = neighbors.contains { structure.atoms[$0].x < atom.x - 0.3 }
        let toLeft = bondsRight && !bondsLeft

        let element = text(atom.element)
        let half = element.measure(in: .init(width: 1000, height: 1000)).width / 2
        context.draw(element, at: point)

        // Between two bonds there is no room beside the atom, so its one hydrogen goes above or below, as in "NH" of arginine.
        if bondsLeft, bondsRight, atom.hydrogens == 1, atom.charge == 0 {
            let bondsBelow = neighbors.allSatisfy { structure.atoms[$0].y > atom.y }
            context.draw(text("H"), at: CGPoint(x: point.x, y: point.y + (bondsBelow ? -1 : 1) * size * 0.95))
            return
        }

        var hydrogens: [(GraphicsContext.ResolvedText, Double)] = []
        if atom.hydrogens > 0 { hydrogens.append((text("H"), 0)) }
        if atom.hydrogens > 1 { hydrogens.append((text("\(atom.hydrogens)", 0.68), size * 0.26)) }
        let charge = atom.charge == 0 ? nil : (text(atom.charge > 0 ? "+" : "−", 0.76), -size * 0.36)

        // Written as "H₂N" or "⁻O" on the left, "NH₂" or "O⁻" on the right.
        let parts = toLeft ? [charge].compactMap(\.self) + hydrogens : hydrogens + [charge].compactMap(\.self)
        let widths = parts.map { $0.0.measure(in: .init(width: 1000, height: 1000)).width }
        var x = toLeft ? point.x - half - widths.reduce(0, +) : point.x + half
        for ((part, dy), width) in zip(parts, widths) {
            context.draw(part, at: CGPoint(x: x + width / 2, y: point.y + dy))
            x += width
        }
    }
}

private func + (p: CGPoint, v: CGVector) -> CGPoint { CGPoint(x: p.x + v.dx, y: p.y + v.dy) }
private func - (p: CGPoint, v: CGVector) -> CGPoint { CGPoint(x: p.x - v.dx, y: p.y - v.dy) }
private func * (v: CGVector, s: Double) -> CGVector { CGVector(dx: v.dx * s, dy: v.dy * s) }
