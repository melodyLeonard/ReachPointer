import Foundation

@main struct Simulation {
  static func main() {
    let width = 3440.0
    let mm = 816.598
    let p = shiftGaze(CGPoint(x: 0.5, y: 0.5), cm: -10, mm: mm)
    precondition(abs((0.5 - p.x) * width - 421.26) < 1)
    let grid = [0.1, 0.5, 0.9].flatMap { y in [0.09, 0.5, 0.91].map { x in CGPoint(x: x, y: y) } }
    let validation = [
      CGPoint(x: 0.26, y: 0.27), CGPoint(x: 0.73, y: 0.32), CGPoint(x: 0.67, y: 0.71),
      CGPoint(x: 0.24, y: 0.77), CGPoint(x: 0.5, y: 0.5),
    ]
    func eye(_ p: CGPoint, _ t: Double, _ moving: Bool = true) -> Eye {
      let x = p.x - 0.5
      let y = p.y - 0.5
      let yaw = moving ? 0.08 * sin(t) : 0
      let pitch = moving ? 0.046 * cos(t * 1.7) : 0
      let tx = moving ? 0.016 * cos(t) : 0
      let ty = moving ? 0.012 * sin(t * 1.7) : 0
      return Eye(
        vector: [
          -0.28 * x - yaw * 0.5 - tx * 0.3 + 0.001 * sin(t * 23),
          0.16 * y - pitch * 0.42 - ty * 0.3 + 0.001 * cos(t * 19), yaw, pitch, 0.5 + tx, 0.45 + ty,
          0.09 + 0.003 * sin(t), 0.02 * cos(t),
        ], width: 310)
    }
    var results = [Double]()
    var plain = [Double]()
    for seed in 0..<40 {
      let rows = grid.enumerated().map {
        (eye($0.element, Double(seed) + Double($0.offset) * 1.1), $0.element)
      }
      let tuned = Model.tuned(rows, size: CGSize(width: width, height: 1440))
      let basic = Model(rows.map { (Eye(vector: Array($0.0.vector.prefix(2)), width: 310), $0.1) })
      for (i, p) in validation.enumerated() {
        let e = eye(p, Double(seed + i) + 0.4)
        func err(_ guess: CGPoint?) -> Double {
          guard let guess else { return width }
          return hypot((guess.x - p.x) * width, (guess.y - p.y) * 1440)
        }
        results.append(err(tuned.predict(e)))
        plain.append(err(basic.predict(Eye(vector: Array(e.vector.prefix(2)), width: 310))))
      }
    }
    print(
      "200 synthetic targets, median error in points, iris alone", Int(median(plain)), "with pose",
      Int(median(results)))
    precondition(median(results) < median(plain))
  }
}
