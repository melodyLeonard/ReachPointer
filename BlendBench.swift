import Foundation

@main struct Bench {
  static func main() throws {
    let prefs = UserDefaults.standard.persistentDomain(forName: "local.reachpointer.mac") ?? [:]
    guard
      let key = prefs.keys.first(where: {
        $0.hasPrefix("v1-") && $0.contains("3440") && prefs[$0] is Data
          && prefs["iris2-" + $0] is Data
      }), let vb = prefs[key] as? Data, let ib = prefs["iris2-" + key] as? Data
    else {
      print("No LG pair")
      return
    }
    let v = try JSONDecoder().decode(Model.self, from: vb)
    let i = try JSONDecoder().decode(Model.self, from: ib)
    let base = Blend(vision: v, iris: i, size: CGSize(width: 3440, height: 1440))
    let size = CGSize(width: 3440, height: 1440)
    print("Iris weight", base.irisWeight)
    // Synthesize feature vectors for a desired gaze by solving the minimum norm linear inverse.
    func observe(_ model: Model, _ p: CGPoint, _ seed: Double) -> CGPoint? {
      let x = model.weights.map { $0[0] }
      let y = model.weights.map { $0[1] }
      func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { $0 * $1 }.reduce(0, +) }
      let a = dot(x, x)
      let b = dot(x, y)
      let c = dot(y, y)
      let det = a * c - b * b
      let q = p - (model.intercept ?? CGPoint(x: 0.5, y: 0.5))
      let u = (c * q.x - b * q.y) / det
      let w = (a * q.y - b * q.x) / det
      var f = model.mean
      for k in f.indices {
        let noise = 0.15 * sin(13.89 * Double(k) + seed)
        f[k] += (u * x[k] + w * y[k] + noise) * model.scale[k]
      }
      return model.predict(Eye(vector: f, width: model.width * (1 + 0.08 * sin(seed))))
    }
    var vision = [Double]()
    var iris = [Double]()
    var combined = [Double]()
    for j in 0..<1000 {
      let n = Double(j)
      let goal = CGPoint(x: 0.5 + 0.3 * sin(n), y: 0.5 + 0.29 * cos(3.45 * n))
      let error = CGPoint(x: 0.025 * cos(1.1 * n), y: 0.018 * sin(n))
      guard let a = observe(v, goal + error, n * 3.1), let b = observe(i, goal + error, n * 2.7)
      else { continue }
      func distance(_ p: CGPoint) -> Double {
        hypot((p.x - goal.x) * size.width, (p.y - goal.y) * size.height)
      }
      vision.append(distance(a))
      iris.append(distance(b))
      combined.append(distance(base.predict(a, b)!))
    }
    print(
      "Simulated samples", combined.count, "median Vision, iris, mix", median(vision), median(iris),
      median(combined))
    let goal = CGPoint(x: 0.5, y: 0.5)
    let shift = CGPoint(x: 0.122, y: 0)
    let biased = PairedFixation(
      vision: goal + shift, iris: goal + shift, target: goal, faceWidth: 330)
    let unbiased = PairedFixation(vision: goal, iris: goal, target: goal, faceWidth: 330)
    let train = Array(repeating: biased, count: 5)
    let corrected = BlendRun(
      visionData: vb, irisData: ib, rows: train + train, base: base, size: size)
    precondition(abs(corrected.mix.offset.x + 0.122) < 0.0001)
    let rejected = BlendRun(
      visionData: vb, irisData: ib, rows: train + Array(repeating: unbiased, count: 5), base: base,
      size: size)
    precondition(rejected.mix.offset == .zero)
    precondition(
      base.predict(goal, nil) == goal && base.predict(nil, goal) == goal
        && base.predict(nil, nil) == nil)
    if let bytes = prefs["fusion1-" + key] as? Data {
      let run = try JSONDecoder().decode(BlendRun.self, from: bytes)
      if run.visionData == vb && run.irisData == ib {
        print(run.summary, run.detail, run.mix)
        let rows = Array(run.rows.suffix(5))
        print("Baseline", base.errors(rows, size), "saved", run.mix.errors(rows, size))
        var vs = base
        vs.irisWeight = 0
        var ir = base
        ir.irisWeight = 1
        print("Vision", vs.errors(rows, size), "Iris", ir.errors(rows, size))
        let bias = rows.map { (run.mix.predict($0.vision, $0.iris)!.x - $0.target.x) * size.width }
        print("Median signed x error, pt", median(bias.map { Double($0) }))
        let replay = BlendRun(visionData: vb, irisData: ib, rows: run.rows, base: base, size: size)
        print("First-pass replay", replay.summary, replay.detail)
        let cv = run.rows.indices.map { j -> Double in
          var train = run.rows
          let held = train.remove(at: j)
          return base.tuned(train, size).errors([held], size)[0]
        }
        print("Leave one fixation out median", (cv.sorted()[4]+cv.sorted()[5])*0.5, "worst", cv.max()!)
        print("Replay coefficients", replay.mix)
        print("Final replay", replay.mix.errors(rows, size))
        print("relative distance", i.width / median(rows.map { $0.faceWidth }))
      }
    }
  }
}
