import Foundation

@main struct Bench {
  static func main() {
    for gain in [0.55, 0.40] {
      var m = Motion()
      var p = CGPoint.zero
      var points = [CGPoint]()
      for i in 0..<160 {
        let t = Double(i)
        let x =
          (i < 100 ? 0.0 : min(100, (t - 100) * 10)) + (i == 55 ? 37 : 0) + 3 * sin(t * 2.3) + 2
          * cos(t * 1.1)
        let h = Hand(center: CGPoint(x: x, y: 3 * cos(t * 1.7)), size: 200, pinch: 1, secondary: 1)
        p = p + m.delta(h, gain: gain * 3440)
        points.append(p)
      }
      let steady = points[10..<100].map { $0.length }.max()!
      print(
        "gain", gain, "idle peak incl outlier", Int(steady), "travel by frame 3,10,20",
        [103, 110, 120].map { Int((points[$0] - points[99]).x) })
    }
  }
}
