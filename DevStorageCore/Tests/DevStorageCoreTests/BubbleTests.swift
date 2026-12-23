import CoreGraphics
import Testing
@testable import DevStorageCore

@Suite struct BubbleTests {
    private func check(_ bubbles: [BubblePacking.Bubble], _ field: BubblePacking.Field) {
        #expect(bubbles.count == field.weights.count)
        for (index, bubble) in bubbles.enumerated() {
            let radius = bubble.diameter / 2, box = CGRect(x: bubble.center.x - radius, y: bubble.center.y - radius, width: bubble.diameter, height: bubble.diameter)
            #expect(field.area.insetBy(dx: -0.5, dy: -0.5).contains(box))
            for other in bubbles[..<index] {
                #expect(hypot(bubble.center.x - other.center.x, bubble.center.y - other.center.y) >= radius + other.diameter / 2)
            }
            for obstacle in field.obstacles {
                let dx = max(obstacle.minX - bubble.center.x, 0, bubble.center.x - obstacle.maxX)
                let dy = max(obstacle.minY - bubble.center.y, 0, bubble.center.y - obstacle.maxY)
                #expect(hypot(dx, dy) >= radius)
            }
        }
    }

    @Test(arguments: [CGSize(width: 1120, height: 740), CGSize(width: 1280, height: 820), CGSize(width: 2200, height: 1300)])
    func bubblesNeverOverlapOrLeaveTheirField(_ size: CGSize) {
        let sky = BubblePacking.Field(weights: [38, 21, 11, 8, 2], area: CGRect(x: 424, y: 12, width: size.width - 440, height: size.height * 0.49 - 30),
                                      obstacles: [CGRect(x: size.width - 290, y: 0, width: 290, height: 62)])
        let sea = BubblePacking.Field(weights: [26, 23, 18, 17, 17, 14, 13, 10, 6, 1, 0.1], area: CGRect(x: 16, y: size.height * 0.5, width: size.width - 32, height: size.height * 0.5 - 14),
                                      obstacles: [CGRect(x: size.width / 2 - 344, y: size.height - 98, width: 688, height: 98)])
        let placed = BubblePacking.place([sky, sea])
        check(placed[0], sky)
        check(placed[1], sea)
        #expect(placed == BubblePacking.place([sky, sea]))
        // One scale: the same share of area per gigabyte above and below the surface.
        let top = placed[0][0].diameter / 38.0.squareRoot(), bottom = placed[1][0].diameter / 26.0.squareRoot()
        #expect(abs(top - bottom) < 0.01)
    }

    @Test func oddInputIsHandled() {
        #expect(BubblePacking.place([], in: CGRect(x: 0, y: 0, width: 100, height: 100)).isEmpty)
        #expect(BubblePacking.place([0, 0], in: CGRect(x: 0, y: 0, width: 100, height: 100)).isEmpty)
        #expect(BubblePacking.place([1], in: .zero).isEmpty)
        #expect(BubblePacking.place(Array(repeating: 1, count: 60), in: CGRect(x: 0, y: 0, width: 400, height: 300)).count == 60)
    }
}
