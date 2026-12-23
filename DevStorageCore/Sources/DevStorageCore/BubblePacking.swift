import CoreGraphics
import Foundation

/// Places circles whose areas follow `weights` inside a rectangle, without overlaps.
/// The same input always gives the same picture.
public enum BubblePacking {
    public struct Bubble: Equatable, Sendable {
        public let center: CGPoint
        public let diameter: CGFloat
    }

    /// Bubbles that belong in one part of the picture.
    public struct Field: Sendable {
        public var weights: [Double]
        public var area: CGRect
        public var obstacles: [CGRect]
        public init(weights: [Double], area: CGRect, obstacles: [CGRect] = []) {
            self.weights = weights; self.area = area; self.obstacles = obstacles
        }
    }

    public static func place(
        _ weights: [Double], in area: CGRect, avoiding obstacles: [CGRect] = [],
        smallest: CGFloat = 76, largest: CGFloat = 260, gap: CGFloat = 8
    ) -> [Bubble] {
        place([Field(weights: weights, area: area, obstacles: obstacles)], smallest: smallest, largest: largest, gap: gap)[0]
    }

    /// Fills several fields at one scale, so equal sizes look equal wherever they are.
    public static func place(_ fields: [Field], smallest: CGFloat = 76, largest: CGFloat = 260, gap: CGFloat = 8) -> [[Bubble]] {
        let nothing = fields.map { _ in [Bubble]() }
        guard let heaviest = fields.flatMap(\.weights).max(), heaviest > 0 else { return nothing }
        var top = largest, low = smallest
        while top > 8 {
            var result: [[Bubble]] = []
            for field in fields {
                let sizes = field.weights.map { max(low, top * CGFloat((max(0, $0) / heaviest).squareRoot())) }
                let order = sizes.indices.sorted { (field.weights[$0], $1) > (field.weights[$1], $0) }
                guard let bubbles = attempt(sizes, order, field.area, field.obstacles, gap) else { break }
                result.append(bubbles)
            }
            if result.count == fields.count { return result }
            top *= 0.94
            // With little room left, small bubbles have to shrink as well.
            if top < smallest * 1.4 { low *= 0.94 }
        }
        return nothing
    }

    private static func attempt(_ sizes: [CGFloat], _ order: [Int], _ area: CGRect, _ obstacles: [CGRect], _ gap: CGFloat) -> [Bubble]? {
        var placed: [Int: Bubble] = [:]
        for (step, index) in order.enumerated() {
            let size = sizes[index], radius = size / 2
            let bounds = area.insetBy(dx: radius, dy: radius)
            guard bounds.width >= 0, bounds.height >= 0, !bounds.isNull else { return nil }
            // Golden-ratio steps scatter the big ones instead of lining them up.
            let spread = order.count == 1 ? 0.5 : (0.18 + Double(step) * 0.618_034).truncatingRemainder(dividingBy: 1)
            let target = CGPoint(x: bounds.minX + bounds.width * spread, y: bounds.minY + bounds.height * (order.count == 1 ? 0.5 : step.isMultiple(of: 2) ? 0.35 : 0.65))
            var best: (point: CGPoint, cost: CGFloat)?
            for x in stride(from: bounds.minX, through: bounds.maxX, by: 9) {
                for y in stride(from: bounds.minY, through: bounds.maxY, by: 9) {
                    let cost = hypot(x - target.x, y - target.y)
                    if let best, best.cost <= cost { continue }
                    let point = CGPoint(x: x, y: y)
                    guard obstacles.allSatisfy({ distance(point, to: $0) >= radius + gap }),
                          placed.values.allSatisfy({ hypot($0.center.x - x, $0.center.y - y) >= radius + $0.diameter / 2 + gap })
                    else { continue }
                    best = (point, cost)
                }
            }
            guard let best else { return nil }
            placed[index] = Bubble(center: best.point, diameter: size)
        }
        return sizes.indices.compactMap { placed[$0] }
    }

    private static func distance(_ point: CGPoint, to rect: CGRect) -> CGFloat {
        hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
    }
}
