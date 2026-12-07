import StorageLensCore
import SwiftUI

struct SunburstArc {
    let node: FileNode
    let depth: Int
    let start: Double
    let end: Double
    let hue: Double

    func color(emphasized: Bool) -> Color {
        let saturation = node.isDirectory ? 0.55 : 0.28
        let brightness = 0.93 - Double(depth - 1) * 0.06
        return Color(
            hue: hue,
            saturation: emphasized ? min(saturation + 0.25, 1) : saturation,
            brightness: emphasized ? 1 : brightness
        )
    }
}

enum SunburstHit {
    case center
    case arc(SunburstArc)
    case none
}

struct SunburstLayout {
    static let maxDepth = 6
    static let minimumSpan = 0.004
    static let empty = SunburstLayout(arcs: [])

    let arcs: [SunburstArc]

    private init(arcs: [SunburstArc]) {
        self.arcs = arcs
    }

    init(focus: FileNode) {
        var arcs: [SunburstArc] = []
        func visit(_ node: FileNode, depth: Int, start: Double, span: Double) {
            guard node.size > 0 else { return }
            var cursor = start
            for child in node.children {
                let childSpan = span * Double(child.size) / Double(node.size)
                guard childSpan >= Self.minimumSpan else { break }
                let hue = (cursor + childSpan / 2) / (2 * .pi)
                arcs.append(SunburstArc(node: child, depth: depth, start: cursor, end: cursor + childSpan, hue: hue))
                if depth < Self.maxDepth {
                    visit(child, depth: depth + 1, start: cursor, span: childSpan)
                }
                cursor += childSpan
            }
        }
        visit(focus, depth: 1, start: 0, span: 2 * .pi)
        self.arcs = arcs
    }

    func hit(_ point: CGPoint, geometry: SunburstGeometry) -> SunburstHit {
        guard let location = geometry.locate(point) else { return .none }
        guard location.depth > 0 else { return .center }
        let arc = arcs.first { $0.depth == location.depth && $0.start <= location.angle && location.angle < $0.end }
        return arc.map(SunburstHit.arc) ?? .none
    }
}

struct SunburstGeometry {
    let center: CGPoint
    let innerRadius: CGFloat
    let ringWidth: CGFloat
    let outerRadius: CGFloat

    init(size: CGSize) {
        center = CGPoint(x: size.width / 2, y: size.height / 2)
        outerRadius = max(min(size.width, size.height) / 2 - 2, 20)
        innerRadius = outerRadius * 0.24
        ringWidth = (outerRadius - innerRadius) / CGFloat(SunburstLayout.maxDepth)
    }

    var centerRect: CGRect {
        CGRect(x: center.x - innerRadius, y: center.y - innerRadius, width: innerRadius * 2, height: innerRadius * 2)
    }

    func path(for arc: SunburstArc) -> Path {
        let inner = innerRadius + ringWidth * CGFloat(arc.depth - 1)
        let outer = inner + ringWidth
        let steps = max(2, Int(((arc.end - arc.start) / (.pi / 90)).rounded(.up)))
        let angles = (0...steps).map { arc.start + (arc.end - arc.start) * Double($0) / Double(steps) }
        var path = Path()
        path.move(to: point(radius: outer, angle: angles[0]))
        for angle in angles.dropFirst() {
            path.addLine(to: point(radius: outer, angle: angle))
        }
        for angle in angles.reversed() {
            path.addLine(to: point(radius: inner, angle: angle))
        }
        path.closeSubpath()
        return path
    }

    func locate(_ point: CGPoint) -> (depth: Int, angle: Double)? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        let radius = hypot(dx, dy)
        if radius < innerRadius { return (0, 0) }
        guard radius < outerRadius else { return nil }
        var angle = atan2(dy, dx) + .pi / 2
        if angle < 0 { angle += 2 * .pi }
        return (Int((radius - innerRadius) / ringWidth) + 1, angle)
    }

    private func point(radius: CGFloat, angle: Double) -> CGPoint {
        let screenAngle = angle - .pi / 2
        return CGPoint(x: center.x + radius * cos(screenAngle), y: center.y + radius * sin(screenAngle))
    }
}

@MainActor
private final class LayoutCache {
    private var key: (focus: ObjectIdentifier, revision: Int)?
    private var layout = SunburstLayout.empty

    func layout(for focus: FileNode, revision: Int) -> SunburstLayout {
        if let key, key.focus == focus.id, key.revision == revision { return layout }
        layout = SunburstLayout(focus: focus)
        key = (focus.id, revision)
        return layout
    }
}

struct SunburstView: View {
    @Environment(AppState.self) private var state
    let record: ScanRecord
    let focus: FileNode
    let revision: Int
    @State private var cache = LayoutCache()
    @State private var menuTarget: FileNode?

    var body: some View {
        let layout = cache.layout(for: focus, revision: revision)
        GeometryReader { proxy in
            let geometry = SunburstGeometry(size: proxy.size)
            let hovered = state.hovered
            let selected = record.selection
            ZStack {
                Canvas { context, _ in
                    var emphasized: [Path] = []
                    for arc in layout.arcs {
                        let path = geometry.path(for: arc)
                        let isEmphasized = arc.node === hovered || arc.node === selected
                        context.fill(path, with: .color(arc.color(emphasized: isEmphasized)))
                        context.stroke(path, with: .color(Color(nsColor: .windowBackgroundColor)), lineWidth: 0.75)
                        if isEmphasized { emphasized.append(path) }
                    }
                    for path in emphasized {
                        context.stroke(path, with: .color(.primary), lineWidth: 2)
                    }
                    context.fill(Path(ellipseIn: geometry.centerRect), with: .color(.secondary.opacity(0.12)))
                }
                CenterLabel(node: hovered.flatMap { $0.isWithin(focus) ? $0 : nil } ?? focus, focus: focus)
                    .frame(width: geometry.innerRadius * 1.7, height: geometry.innerRadius * 1.7)
                    .position(geometry.center)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    if case .arc(let arc) = layout.hit(point, geometry: geometry) {
                        state.hovered = arc.node
                        menuTarget = arc.node
                    } else {
                        state.hovered = nil
                    }
                case .ended:
                    state.hovered = nil
                }
            }
            .onTapGesture(coordinateSpace: .local) { point in
                switch layout.hit(point, geometry: geometry) {
                case .center: state.goUp()
                case .arc(let arc): state.focus(on: arc.node)
                case .none: break
                }
            }
            .contextMenu {
                if let menuTarget {
                    ItemMenu(node: menuTarget)
                }
            }
        }
    }
}

private struct CenterLabel: View {
    let node: FileNode
    let focus: FileNode

    var body: some View {
        VStack(spacing: 3) {
            Text(node.displayName)
                .font(.headline)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            Text(formatBytes(node.size))
                .font(.title3.weight(.semibold))
                .monospacedDigit()
            if node !== focus {
                Text(formatPercent(node.size, of: focus.size))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if focus.parent != nil {
                Text("Click to go up")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .minimumScaleFactor(0.6)
    }
}
