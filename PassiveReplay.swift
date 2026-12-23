import Foundation

// Only aggregate counts and errors leave the in-memory profile.
@main struct PassiveReplay {
  static func main() throws {
    let prefs = UserDefaults.standard.persistentDomain(forName: "local.reachpointer.mac") ?? [:]
    let size = CGSize(width: 3440, height: 1440)
    let keys = prefs.keys.filter {
      $0.hasPrefix("fusion1-") && $0.contains("3440") && $0.hasSuffix("-steady2-passive-v1")
    }
    guard keys.count == 1, let key = keys.first, let bytes = prefs[key] as? Data else {
      print("Expected one LG passive profile with accepted clicks.")
      return
    }
    let p = try JSONDecoder().decode(PassiveProfile.self, from: bytes)
    print(
      "Training", p.rows.count, "regions", PassiveProfile.coverage(p.rows, size), "checks",
      p.checks.count, "validated", p.approved)
    if CommandLine.arguments.contains("--regions") { explore(p, size) }
    let all = p.rows + p.checks
    let labeled = all.filter { $0.referenceOnly != true }
    let pairs = labeled.indices.reduce(0) { count, i in
      count
        + labeled.prefix(i).filter {
          (0.01..<48).contains(($0.target - labeled[i].target).length)
        }.count
    }
    print(
      "Total", all.count, "usable baseline", labeled.count, "nearby pairs", pairs,
      "confirmed short approaches", p.shortCount)
    print("Relative moves", p.moveCount, "in fit", p.fittedMoves?.count ?? 0)
    for (key, value) in (p.counts ?? [:]).sorted(by: { $0.key < $1.key }) { print(key, value) }
    guard p.fittedCount <= p.rows.count, p.fittedCount >= 24, !p.checks.isEmpty else { return }
    let compare = CommandLine.arguments.contains("--pending-moves")
    if compare {
      print("Exploratory replay with pending moves only. No changes to the current model.")
    }
    let fit = DifferentialFit(
      Array(p.rows.prefix(p.fittedCount)), size, moves: (compare ? p.moves : p.fittedMoves) ?? [])
    var before = [Double]()
    var after = [Double]()
    var used = 0
    for r in p.checks {
      let adjustment = fit.offset(r.features, r.baseline)
      if adjustment != nil { used += 1 }
      before.append((r.baseline - r.target).length)
      after.append((r.baseline + (adjustment ?? .zero) - r.target).length)
    }
    print("Eligible estimates", used, "of", before.count)
    for (label, errors) in [("Original", before), ("Candidate", after)] {
      print(
        label, "median", Int(median(errors)), "mean",
        Int(errors.reduce(0, +) / Double(errors.count)),
        "p90", Int(errors.sorted()[Int(Double(errors.count - 1) * 0.9)]), "within 42pt",
        errors.filter { $0 <= 42 }.count)
    }
  }
}

extension PassiveReplay {
  // Keep the real approval checks separate. All variants are offline only.
  static func explore(_ p: PassiveProfile, _ size: CGSize) {
    guard p.rows.count >= 24 else { return }
    func cell(_ row: GazeExample) -> Int {
      Int(row.target.x * 4 / size.width) + 4 * Int(row.target.y * 3 / size.height)
    }
    let regions = Dictionary(grouping: p.rows, by: cell)
    guard regions.count >= 4 else { return }
    let moves = p.moves ?? []
    func average(_ values: [Double]) -> Double {
      values.reduce(0, +) / Double(max(1, values.count))
    }
    print(
      "Exploratory leave-one-region-out, equal region weight. No approval checks in training or tuning."
    )
    print(
      "Rows", p.rows.count, "regions", regions.count, "moves", moves.count, "frozen rows",
      p.fittedCount)
    for ridge in [3.0, 12, 36, 108] {
      var direct = [Double]()
      var misses = 0
      var regionsImproved = 0
      var old = [Double]()
      var new = [Double]()
      for id in regions.keys.sorted() {
        let fit = DifferentialFit(
          p.rows.filter { cell($0) != id }, size, moves: moves, ridge: ridge)
        var errors = [Double]()
        var before = [Double]()
        var after = [Double]()
        for row in regions[id]! {
          let eye = Eye(vector: Array(row.features.vector.prefix(34)), width: row.features.width)
          if let u = fit.absolute.predict(eye) {
            errors.append((pixels(u, size) - row.target).length)
          } else {
            misses += 1
          }
          guard row.referenceOnly != true else { continue }
          let offset = fit.offset(row.features, row.baseline) ?? .zero
          before.append((row.baseline - row.target).length)
          after.append((row.baseline + offset - row.target).length)
        }
        if !errors.isEmpty { direct.append(average(errors)) }
        if !before.isEmpty {
          old.append(average(before))
          new.append(average(after))
          if average(after) < average(before) { regionsImproved += 1 }
        }
      }
      print(
        "ridge", ridge, "direct mean", Int(average(direct)), "abstained", misses,
        "bounded baseline / adjusted", average(old), average(new), "regions improved",
        regionsImproved, "of", old.count)
    }
    guard !moves.isEmpty else { return }
    print(
      "Weak directional cues, one saved movement excluded per fit. Mouse displacement is a proxy.")
    print("No movement mean miss", average(moves.map { $0.shift.length }))
    for scale in [0.0, 1.0 / 3, 1, 3, 9] {
      var errors = [Double]()
      let gains = [0.1, 0.2, 0.35, 0.5]
      var reduced = gains.map { _ in [Double]() }
      var right = 0
      for i in moves.indices {
        let rest = moves.indices.filter { $0 != i }.map { moves[$0] }
        let fit = DifferentialFit(p.rows, size, moves: scale == 0 ? [] : rest, motionScale: scale)
        let m = moves[i]
        let u = fit.differential.predict(Eye(vector: m.change, width: 1), preserveEdges: true)
        let raw = u.map { pixels($0 - CGPoint(x: 0.5, y: 0.5), size) * 2 } ?? .zero
        let step = raw * (32 / max(32, raw.length))
        if step.x * m.shift.x + step.y * m.shift.y > 0 { right += 1 }
        errors.append((step - m.shift).length)
        for j in gains.indices {
          reduced[j].append((step * gains[j] - m.shift).length)
        }
      }
      print(
        "scale", scale, "direction", right, "of", moves.count, "bounded mean miss", average(errors))
      print("Mean misses at gains", gains, reduced.map(average))
    }
  }
}
