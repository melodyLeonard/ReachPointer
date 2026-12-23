import Foundation

@main struct FocusBench {
  static func main() throws {
    let size = CGSize(width: 3440, height: 1440)
    let prefs = UserDefaults.standard.persistentDomain(forName: "local.reachpointer.mac") ?? [:]
    let data =
      prefs.first {
        $0.key.hasPrefix("fusion1-") && $0.key.contains("3440")
          && $0.key.hasSuffix("-steady2-replay")
      }?.value as? Data
    let recorded = try data.map { try JSONDecoder().decode(Trace.self, from: $0) }
    let center = CGPoint(x: 0.5, y: 0.5)
    var samples = [GazeReading]()
    for n in 0..<180 {
      let k = Double(n)
      let blink = (50...54).contains(n) || (132...137).contains(n)
      var p =
        center
        + unit(CGPoint(x: 62 * sin(k * 1.4) + 30 * cos(k * 0.3), y: 45 * cos(k * 0.76)), size)
      if n == 80 || blink { p = CGPoint(x: 0.98, y: 0.1) }
      samples.append(GazeReading(t: k / 24, point: p, opening: blink ? 0.04 : 0.24))
    }
    let trace = recorded ?? Trace(size: size, target: center, frames: samples)
    guard let settings = trace.tune(Stability()) else { fatalError("No usable trace") }
    print(recorded == nil ? "Synthetic" : "C922", settings.result, "eyelid cutoff", settings.eyelid)
    let usable = trace.frames.compactMap { $0.opening >= settings.eyelid ? $0.point : nil }
    let c = midpoint(usable)
    let jitter = usable.map { pixels($0 - c, size).length }.sorted()
    print(
      "Full trace raw radial p95", jitter[Int(Double(jitter.count - 1) * 0.95)], "filtered",
      Trace.jitter(trace.frames, settings, size))
    let baseline = usable.map { pixels($0 - c, size) }
    var drops = 0
    for rate in [15, 24, 30] {
      var fixation = Fixation()
      var anim = SmoothPointer()
      var goal: CGPoint?
      var previous: CGPoint?
      var during = 0.0
      var settle = Double.infinity
      var frame = 0
      for tick in 0..<360 {
        let t = Double(tick) / 60
        if tick * rate >= frame * 60 {
          let blink = (1.0..<1.22).contains(t)
          let target = CGPoint(x: t < 3 ? 900 : 2600, y: t < 3 ? 450 : 960)
          let p = target + baseline[frame % baseline.count]
          goal = fixation.sample(
            GazeReading(t: t, point: unit(p, size), opening: blink ? 0.01 : 0.3), settings, size)
          frame += 1
        }
        if let p = anim.advance(goal, t, hold: fixation.suspended) {
          if let previous, t >= 1 && t < 1.2 { during = max(during, (p - previous).length) }
          if t >= 3 && (p - CGPoint(x: 2600, y: 960)).length < max(120, settings.radius * 1.5) {
            settle = min(settle, t - 3)
          }
          previous = p
        }
      }
      print(rate, "fps, blink motion", during, "pt, large jump to tolerance", settle, "s")
      precondition(during < 0.001 && settle < 1)
      if fixation.sample(GazeReading(t: 7, point: nil, opening: 0), settings, size) == nil {
        drops += 1
      }
    }
    // Rotate the start of the measured noise and replay it over multiple screen locations.
    var radial = [Double]()
    var settling = [Double]()
    var movement = [Double]()
    for seed in 0..<60 {
      var f = Fixation()
      var anim = SmoothPointer()
      var last = CGPoint.zero
      var first: Double?
      let target = CGPoint(x: seed % 2 == 0 ? 800 : 2560, y: seed % 3 == 0 ? 460 : 970)
      var goal: CGPoint?
      var samples = [CGPoint]()
      for tick in 0..<240 {
        let t = Double(tick) / 60
        if (tick * 24) / 60 != ((tick - 1) * 24) / 60 || tick == 0 {
          let n = tick * 24 / 60
          let noise = baseline[(seed * 17 + n) % baseline.count]
          var p = (t < 2 ? CGPoint(x: 1720, y: 720) : target) + noise
          if n == 26 { p = CGPoint(x: 140, y: 140) }
          let blink = (1.2..<1.36).contains(t)
          goal = f.sample(
            GazeReading(t: t, point: unit(p, size), opening: blink ? 0.04 : 0.28), settings, size)
        }
        if let p = anim.advance(goal, t, hold: f.suspended) {
          if t > 0.5 && t < 1.95 { samples.append(p) }
          if t >= 2 && first == nil && (p - target).length < 150 { first = t - 2 }
          if t > 3 { radial.append((p - target).length) }
          last = p
        }
      }
      let center = midpoint(samples)
      movement.append(samples.map { ($0 - center).length }.max()!)
      settling.append(first ?? 2)
      precondition(last.x.isFinite)
    }
    print(
      "60 shifted noise trials. Median peak fixation movement", median(movement), "p95",
      movement.sorted()[56], "median time within 150pt", median(settling), "median settled miss",
      median(radial), "p95 miss", radial.sorted()[radial.count * 95 / 100])
    precondition(drops == 3)
    var fine = Stability()
    fine.radius = 110
    for offset in [CGPoint(x: 32, y: 0), CGPoint(x: 0, y: -48), CGPoint(x: -80, y: 0)] {
      var tracker = Fixation()
      let origin = pixels(center, size)
      for n in 0..<80 {
        let noise = CGPoint(x: n % 2 == 0 ? -9 : 9, y: n % 2 == 0 ? 4 : -4)
        let input = origin + (n < 32 ? .zero : offset) + noise
        let out = tracker.sample(
          GazeReading(t: Double(n) / 24, point: unit(input, size), opening: 0.3), fine, size)
        if n >= 8 && n < 32 { precondition((out! - origin).length < 1) }
        if n >= 56 { precondition((out! - origin - offset).length < 12) }
      }
    }
    print("Low-noise 32, 48 and 80 point steps passed.")
    for shift in [0.0, 16.0, -24.0] {
      var tracker = Fixation()
      let start = pixels(center, size)
      for n in 0..<90 {
        let sign = n.isMultiple(of: 2) ? 1.0 : -1.0
        let observation = start + CGPoint(x: sign * 13 + (n < 30 ? 0 : shift), y: sign * 82)
        let out = tracker.sample(
          GazeReading(t: Double(n) / 24, point: unit(observation, size), opening: 0.3), fine, size)
        if n >= 60 {
          precondition(abs(out!.x - start.x - 0.72 * shift) < 1 && abs(out!.y - start.y) < 1)
        }
      }
    }
    print("Quiet-axis 16 and 24 point movements and stationary hold passed.")
    // A noisy vertical axis must not hide a small horizontal step.
    var micro = Fixation()
    let origin = pixels(center, size)
    var held = origin
    for n in 0..<145 {
      let shift = n < 30 ? 0.0 : n < 95 ? 32.0 : 650.0
      let blink = (70...73).contains(n)
      let sign = n.isMultiple(of: 2) ? 1.0 : -1.0
      let raw = origin + CGPoint(x: shift + sign * 12, y: sign * 90)
      let frame = GazeReading(
        t: Double(n) / 24, point: unit(raw, size), opening: blink ? 0.02 : 0.3)
      guard let p = micro.sample(frame, fine, size) else { continue }
      if n < 30 { precondition((p - origin).length < 1) }
      if n == 65 {
        precondition((12...28).contains(p.x - origin.x) && abs(p.y - origin.y) < 1)
        held = p
      }
      if blink { precondition(micro.suspended && p == held) }
      if n >= 110 { precondition(abs(p.x - origin.x - 650) < 15) }
    }
    print("Fine step, blink hold and subsequent large movement passed.")
    var map = Stability()
    let q = CGPoint(x: 0.58, y: 0.43)
    map.add(Correction(estimate: q, intended: center))
    precondition((map.corrected(q, size) - center).length < 0.0001)
    precondition(pixels(map.corrected(.zero, size), size).length < 1)
    if let bytes = prefs.first(where: {
      $0.key.hasPrefix("fusion1-") && $0.key.contains("3440") && $0.key.hasSuffix("-steady2")
    })?.value as? Data {
      let live = try JSONDecoder().decode(Stability.self, from: bytes)
      let errors = live.corrections.map {
        pixels(live.corrected($0.estimate, size) - $0.intended, size).length
      }
      print(
        "Saved points checked", errors.count, "largest exact anchor mismatch", errors.max() ?? 0)
    }
    var edgeMap = Stability()
    edgeMap.add(Correction(estimate: CGPoint(x: 0, y: 0.5), intended: CGPoint(x: 0.1, y: 0.5)))
    let near = edgeMap.corrected(CGPoint(x: -0.04, y: 0.5), size)
    let far = edgeMap.corrected(CGPoint(x: -0.08, y: 0.5), size)
    precondition(abs((near.x - far.x) - 0.04) < 0.001 && far.x > 0)
    precondition(edgeMap.corrected(CGPoint(x: -0.2, y: 0.5), size).x == 0)
    print("Separate movements near a previously clipped edge passed.")
    print("Loss timeout and local correction passed.")
  }
}
