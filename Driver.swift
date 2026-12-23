import AVFoundation
import SwiftUI

enum Mode: String, CaseIterable {
  case blend = "Gaze + hand"
  case hand = "Hand only"
  case eye = "Gaze only"
}
let targets = [
  (0.5, 0.5), (0.09, 0.1), (0.5, 0.1), (0.91, 0.1), (0.91, 0.5), (0.91, 0.9), (0.5, 0.9),
  (0.09, 0.9), (0.09, 0.5), (0.28, 0.29), (0.73, 0.32), (0.69, 0.74), (0.26, 0.71), (0.5, 0.5),
].map { CGPoint(x: $0.0, y: $0.1) }
extension NSScreen {
  var number: UInt32 {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
      ?? CGMainDisplayID()
  }
}
final class TargetWindow: NSWindow { override var canBecomeKey: Bool { true } }
final class Driver: ObservableObject {
  @Published var testing = false
  var quick = false
  @Published var pinchScale = 1.0
  @Published var customPinch = true
  var pinchMultiplier: Double { customPinch ? pinchScale : 1 }

  var pinchHistory = [Double]()
  @Published var testStep = 0
  @Published var summary = ""
  var testBegin = 0.0
  var testLocations: [CGPoint] {
    if quick {
      return [
        CGPoint(x: 0.5, y: 0.50), CGPoint(x: 0.5 + 80 / display.width, y: 0.50),
        CGPoint(x: 0.5, y: 0.5 + 95 / display.height),
      ].map { location($0) }
    }
    let w = display.width
    return [
      (0.50, 0.5), (0.5 + 80 / w, 0.5), (0.06, 0.10), (0.50, 0.10), (0.94, 0.10), (0.94, 0.5),
      (0.94 - 100 / w, 0.5), (0.94, 0.90), (0.5, 0.9), (0.06, 0.9), (0.06, 0.5),
      (0.06 + 64 / w, 0.5),
    ].map { location(CGPoint(x: $0.0, y: $0.1)) }
  }
  var outcomes = [ClickResult]()
  var path = [GazeReading]()
  var testPoints = [CGPoint]()
  func clickTest(short: Bool = false) {
    guard running, !active, let monitor, model != nil else { return }
    pause()
    mode = .eye
    quick = short
    pinchHistory = []
    testStep = 0
    testing = true
    outcomes = []
    path = []
    testPoints = []
    testPoint = location(CGPoint(x: 0.5, y: 0.5))
    testBegin = CACurrentMediaTime()
    goal = testLocations[0]
    progress = 0
    showOverlay(monitor)
  }
  func observeTest(_ reading: GazeReading, _ hand: Hand?) {
    let elapsed = reading.t - testBegin
    let duration = quick ? 6.0 : 4.0
    pinchHistory.append(hand?.pinch ?? -1)
    progress = min(1, elapsed / duration)
    let movable = !opticalPause && gaze != nil
    let click = movable ? pinch.update(hand, reading.t, scale: pinchMultiplier) : nil
    if !movable { pinch = Pinch() }
    path.append(
      GazeReading(
        t: elapsed, point: reading.point, opening: reading.opening,
        recovered: recovery.outputFromPose && movable ? gaze : nil))
    if movable, elapsed > 0.6, let point = testPoint { testPoints.append(point - display.origin) }
    let clicked = click == .left && elapsed > 0.6
    guard clicked || elapsed >= duration else { return }
    let point = clicked ? testPoint.map { $0 - display.origin } : nil
    let result = ClickResult(
      goal: goal - display.origin, click: point, points: testPoints, trace: path,
      pinch: pinchHistory)
    pinchHistory = []
    outcomes.append(result)
    path = []
    testPoints = []
    pinch = Pinch()
    if outcomes.count == testLocations.count {
      let clicked = outcomes.compactMap { $0.miss }
      let hits = clicked.filter { $0 <= 42 }.count
      summary =
        "\(hits)/\(outcomes.count) hits · \(clicked.count) clicks · "
        + (clicked.isEmpty ? "No pinch clicks" : "median miss \(Int(median(clicked))) pt")
      if quick, let last = UserDefaults.standard.data(forKey: stableKey + "-quick") {
        UserDefaults.standard.set(last, forKey: stableKey + "-previousQuick")
      }
      UserDefaults.standard.set(
        try? JSONEncoder().encode(outcomes), forKey: stableKey + (quick ? "-quick" : "-clicks"))
      pause("Click test complete · calibration unchanged")
      return
    }
    testStep += 1
    goal = testLocations[testStep]
    testBegin = reading.t
    progress = 0
  }
  @Published var stability = Stability()
  var fix = Fixation(), smooth = SmoothPointer()
  var refreshTimer: Timer?
  var aimPixel: CGPoint?
  @Published var opticalPause = false

  @Published var lesson: Lesson?
  enum Lesson { case focus, choose, measure, adjust }
  @Published var mark = CGPoint.zero
  @Published var estimate = CGPoint.zero
  @Published var intended = CGPoint.zero
  var burst = [(Eye?, Eye?)]()
  var lessonFrames = [GazeReading]()
  var lessonStart = 0.0
  var stableKey: String { profileKey + "-steady2" }
  func restoreStability() {
    stability =
      UserDefaults.standard.data(forKey: stableKey).flatMap {
        try? JSONDecoder().decode(Stability.self, from: $0)
      } ?? Stability()
    if stability.revision != 3, !stability.result.isEmpty,
      let bytes = UserDefaults.standard.data(forKey: stableKey + "-replay"),
      let trace = try? JSONDecoder().decode(Trace.self, from: bytes), trace.size == display.size,
      var updated = trace.tune(Stability())
    {
      updated.seat = stability.seat
      updated.corrections = stability.corrections
      updated.result =
        "Steady gaze · \(trace.frames.count) frames · hold \(Int(updated.radius)) pt · \(updated.corrections.count) corrections"
      stability = updated
      saveStability()
    }
  }
  func saveStability() {
    UserDefaults.standard.set(try? JSONEncoder().encode(stability), forKey: stableKey)
    if learningAvailable { invalidateFit() }
  }
  func undoPoint() {
    guard !stability.corrections.isEmpty else { return }
    stability.corrections.removeLast()
    stability.result = "Last correction removed"
    saveStability()
    reset()
  }
  func beginLesson(_ kind: Lesson) {
    guard let monitor, running, !active else { return }
    pause()
    mark = CGPoint(x: 0.5, y: 0.5)
    lesson = kind
    lessonStart = CACurrentMediaTime()
    progress = 0
    showOverlay(monitor)
  }
  func place(_ p: CGPoint) {
    let q = CGPoint(x: min(1, max(0, p.x)), y: min(1, max(0, p.y)))
    if lesson == .choose {
      mark = q
      lessonStart = CACurrentMediaTime()
      progress = 0
      lesson = .measure
    } else if lesson == .adjust {
      intended = q
    }
  }
  func commitPoint() {
    guard lesson == .adjust else { return }
    stability.add(Correction(estimate: estimate, intended: intended))
    stability.result = "Local correction saved · \(stability.corrections.count) points"
    saveStability()
    pause("Correction applied. Undo is available.")
  }
  func lessonFrame(_ reading: GazeReading, _ frame: Sample) {
    guard lesson == .measure || lesson == .focus else { return }
    let auto = lesson == .focus
    let elapsed = reading.t - lessonStart
    let length = auto ? 9.0 : 2.8
    progress = min(1, elapsed / length)
    guard elapsed > (auto ? 1.5 : 0.95) else { return }
    burst.append(frame.multiple || frame.error != nil ? (nil, nil) : (frame.eye, frame.iris))
    lessonFrames.append(GazeReading(t: elapsed, point: reading.point, opening: reading.opening))
    guard elapsed >= length else { return }
    let samples = lessonFrames.filter { $0.opening >= stability.eyelid }.compactMap { $0.point }
    if auto {
      var trace = Trace(size: display.size, target: mark, frames: lessonFrames)
      var tuned = trace.tune(stability)
      var changed = false
      if combined, let v = previous, let i = irisModel, let mix {
        let ids = lessonFrames.indices.filter {
          lessonFrames[$0].t < 5.2 && lessonFrames[$0].opening > 0.105 && burst[$0].0 != nil
            && burst[$0].1 != nil
        }
        if ids.count >= 18 {
          let seat = Seat(
            vision: typical(ids.map { burst[$0].0! }), iris: typical(ids.map { burst[$0].1! }))
          var frames = [GazeReading]()
          for j in lessonFrames.indices {
            let row = lessonFrames[j]
            var p: CGPoint?
            if let a = burst[j].0, let b = burst[j].1 { p = seat.map(a, b, v, i, mix) }
            frames.append(GazeReading(t: row.t, point: p, opening: row.opening))
          }
          let alternate = Trace(size: display.size, target: mark, frames: frames)
          func quality(_ tr: Trace, _ s: Stability?) -> Double {
            guard let s else { return .infinity }
            let tail = tr.frames.filter { $0.t > 5.3 }
            let e = tail.compactMap { row -> Double? in
              guard let p = row.point, row.opening >= s.eyelid else { return nil }
              return pixels(s.corrected(p, display.size) - mark, display.size).length
            }
            guard e.count > 15 else { return .infinity }
            return median(e) + Double(tail.count - e.count) * 2
          }
          if var adjusted = alternate.tune(Stability()),
            quality(alternate, adjusted) + 5 < quality(trace, tuned)
          {
            adjusted.seat = seat
            trace = alternate
            tuned = adjusted
            changed = true
          }
        }
      }
      guard let tuned else {
        pause("Too few consistent frames. Kept previous settings.")
        return
      }
      // A replacement seat uses a different coordinate system. Preserve the
      // outgoing map with its trace instead of merging incompatible estimates.
      if changed && !stability.corrections.isEmpty {
        for suffix in ["", "-replay"] {
          if let data = UserDefaults.standard.data(forKey: stableKey + suffix) {
            UserDefaults.standard.set(data, forKey: stableKey + "-previousSeat" + suffix)
          }
        }
      }
      stability = tuned
      setTrim(0)
      UserDefaults.standard.set(try? JSONEncoder().encode(trace), forKey: stableKey + "-replay")
      saveStability()
      pause(
        changed ? "Updated seat reference · pointer paused" : "Focus test saved · pointer paused")
    } else {
      guard samples.count >= 8 else {
        pause("Lost sight of the eyes. No changes saved.")
        return
      }
      estimate = midpoint(samples)
      intended = stability.corrected(estimate, display.size)
      lesson = .adjust
    }
  }
  func resetFocus() {
    recovery.interrupt()
    passive.clearTransient()
    validSince = CACurrentMediaTime()
    basePixel = nil
    fix = Fixation()
    smooth = SmoothPointer()
    aimPixel = nil
    opticalPause = false
  }
  func drawGaze() {
    guard running, lesson == nil, index == nil, mode == .eye, !scroll, active || testPoint != nil
    else { return }
    let t = CACurrentMediaTime()
    guard t - last < 0.18, !opticalPause, !pinch.freeze,
      let pixel = smooth.advance(aimPixel, t, hold: false)
    else { return }
    let point = (pixel + display.origin).clipped(display)
    if testPoint != nil {
      testPoint = point
      if holding && !testing { box = point + offset }
    } else if active && (point - cursor).length > 0.8 {
      post(pinch.dragging ? .leftMouseDragged : .mouseMoved, point)
    }
  }
  @Published var screens = NSScreen.screens
  @Published var target =
    UserDefaults.standard.object(forKey: "target") as? UInt32 ?? NSScreen.screens.max(by: {
      $0.frame.width < $1.frame.width
    })?.number ?? CGMainDisplayID()
  var monitor: NSScreen? { screens.first { $0.number == target } ?? screens.first }
  func screen() -> CGRect { CGDisplayBounds(monitor?.number ?? CGMainDisplayID()) }
  func location(_ p: CGPoint) -> CGPoint {
    let r = screen()
    return CGPoint(x: r.minX + p.x * r.width, y: r.minY + p.y * r.height)
  }
  @Published var dual = UserDefaults.standard.bool(forKey: "dual")
  @Published var stats = ""
  @Published var testPoint: CGPoint?
  @Published var testClicks = 0
  var metrics = Metrics()
  let second = Camera()
  var otherID = ""
  var secondTime = 0.0
  var otherSample = Sample()
  var other: AVCaptureDevice? { dual ? devices.first { $0.uniqueID != selected?.uniqueID } : nil }
  var layout = [CGRect]()
  var lastEye = 0.0
  @Published var devices = [AVCaptureDevice]()
  @Published var choice = UserDefaults.standard.string(forKey: "camera") ?? ""
  @Published var name = "Camera off"
  @Published var message = "Start the camera to check your position."
  @Published var active = false
  @Published var running = false
  @Published var frame: CGImage?
  @Published var sample = Sample()
  @Published var mode = Mode.eye
  @Published var gain = 0.55
  @Published var model: Model?

  @Published var trim = 0.0
  @Published var report = ""
  var profileKey: String { combined ? "fusion1-" + key : useIris ? "iris2-" + key : key }
  var mm: Double { CGDisplayScreenSize(target).width }
  @Published var tracker = 0
  var combined: Bool { tracker == 0 }
  var useIris: Bool { tracker == 1 }

  var irisModel: Model?
  var mix: Blend?
  var paired = [PairedFixation]()
  var captured = [(CGPoint, CGPoint, Double, Double, Double)]()
  var blendStart = 0.0
  @Published var blendDetail = ""
  @Published var seat = ""
  var seatStats = [(Double, Double, Double)]()
  var mixLabel: String {
    guard let mix else { return "Need both profiles" }
    let i = Int((100 * mix.irisWeight).rounded())
    if let y = mix.verticalWeight { return "Iris · X \(i)% · Y \(Int((100*y).rounded()))%" }
    return "Vision \(100-i)%  ·  Iris \(i)%"
  }
  func loadProfile() {
    pause("Preview only · pointer paused")
    restoreStability()
    let local = UserDefaults.standard
    customPinch = !local.bool(forKey: stableKey + "-defaultPinch")
    let pinchKey = stableKey + "-pinchScale"
    if let stored = local.object(forKey: pinchKey) as? Double {
      pinchScale = stored
    } else if let data = local.data(forKey: stableKey + "-quick"),
      let rows = try? JSONDecoder().decode([ClickResult].self, from: data)
    {
      pinchScale = PinchScale.estimate(rows)
      if pinchScale > 1 { local.set(pinchScale, forKey: pinchKey) }
    } else {
      pinchScale = 1
    }

    defer { configurePassive() }
    let prefs = UserDefaults.standard
    let visionBytes = prefs.data(forKey: key)
    let irisBytes = prefs.data(forKey: "iris2-" + key)
    previous = visionBytes.flatMap { try? JSONDecoder().decode(Model.self, from: $0) }
    irisModel = irisBytes.flatMap { try? JSONDecoder().decode(Model.self, from: $0) }
    model = useIris ? irisModel : previous
    trim = prefs.double(forKey: profileKey + "-trim")
    report = prefs.string(forKey: profileKey + "-result") ?? ""
    mix = nil
    blendDetail = ""
    seat = ""
    seatStats = []
    if combined {
      report = ""
      guard let v = previous, let i = irisModel else {
        model = nil
        return
      }
      mix = Blend(vision: v, iris: i, size: display.size)
      if let data = prefs.data(forKey: profileKey),
        let saved = try? JSONDecoder().decode(BlendRun.self, from: data),
        saved.visionData == visionBytes, saved.irisData == irisBytes
      {
        var run = saved
        if saved.rows.count == 10 && saved.mix.verticalWeight == nil {
          run = BlendRun(
            visionData: saved.visionData, irisData: saved.irisData, rows: saved.rows,
            base: saved.mix, size: display.size)
          if run.mix.verticalWeight != nil {
            prefs.set(try? JSONEncoder().encode(run), forKey: profileKey)
          }
        }
        mix = run.mix
        report = run.summary
        blendDetail = run.detail
      }
    }
  }
  func combineFrame(_ frame: Sample, _ t: Double, _ j: Int) {
    if t - blendStart > 12 {
      pause("Both trackers need a clear view. Existing profiles kept.")
      return
    }
    let elapsed = t - started
    progress = min(1, elapsed / 1.6)
    guard elapsed > 0.65, let vision = frame.eye, let iris = frame.iris, !frame.multiple,
      frame.error == nil, let v = previous?.predict(vision), let i = irisModel?.predict(iris)
    else { return }
    captured.append((v, i, iris.width, iris.vector[4], iris.vector[5]))
    guard elapsed >= 1.6, captured.count >= 8 else { return }
    let vCenter = CGPoint(x: median(captured.map { $0.0.x }), y: median(captured.map { $0.0.y }))
    let iCenter = CGPoint(x: median(captured.map { $0.1.x }), y: median(captured.map { $0.1.y }))
    paired.append(
      PairedFixation(
        vision: vCenter, iris: iCenter, target: dots[j], faceWidth: median(captured.map { $0.2 })))
    if j + 1 < dots.count {
      index = j + 1
      next()
      return
    }
    guard let mix, let vb = UserDefaults.standard.data(forKey: key),
      let ib = UserDefaults.standard.data(forKey: "iris2-" + key)
    else {
      pause()
      return
    }
    let run = BlendRun(visionData: vb, irisData: ib, rows: paired, base: mix, size: display.size)
    UserDefaults.standard.set(try? JSONEncoder().encode(run), forKey: profileKey)
    stability = Stability()
    saveStability()
    self.mix = run.mix
    report = run.summary
    blendDetail = run.detail
    setTrim(0)
    pause("Comparison complete · pointer paused")
  }
  func invalidateFit() {
    recovery.interrupt()
    // A changed mapping needs new validation against the new baseline.
    passive.clearTransient()
    passive.profile.checks = []
    passive.profile.approved = false
    if !passive.profile.rows.isEmpty {
      UserDefaults.standard.set(try? JSONEncoder().encode(passive.profile), forKey: passiveKey)
    }
  }
  func setTrim(_ value: Double) {
    if learningAvailable && value != trim { invalidateFit() }
    trim = value
    UserDefaults.standard.set(value, forKey: profileKey + "-trim")
  }
  var baseline: [Eye] = [], oldMisses = [Double](), horizontal = [Double]()
  var previous: Model?

  @Published var trusted = AXIsProcessTrusted()
  @Published var index: Int?
  @Published var dot: CGPoint?
  @Published var scroll = false
  @Published var progress = 0.0
  let cam = Camera()
  @Published var learning = !UserDefaults.standard.bool(forKey: "disablePassiveLG")
  @Published var learningStatus = "Starts with the C922 and LG in Combined mode"
  var passive = PassiveSession()
  var recovery = PoseRecovery()
  var loadedPassiveKey: String?
  @Published var learningDetails = ""
  func flushLearning() {
    guard passive.dirty, let key = loadedPassiveKey,
      let data = try? JSONEncoder().encode(passive.profile)
    else { return }
    UserDefaults.standard.set(data, forKey: key)
    passive.dirty = false
  }
  var transformerTime = 0.0
  var validSince = 0.0
  var basePixel: CGPoint?
  var passiveKey: String { stableKey + "-passive-v1" }
  var supported: Bool {
    running && combined && model != nil && name.lowercased().contains("c922")
      && monitor?.localizedName.lowercased().contains("lg") == true
      && display.size == CGSize(width: 3440, height: 1440)
  }
  var learningAvailable: Bool { learning && supported }
  func updateLearningStatus() {
    guard learningAvailable else {
      learningStatus = learning ? "Needs Combined · C922 · LG 3440 × 1440" : "Learning off"
      return
    }
    let p = passive.profile
    let events = (p.counts ?? [:]).sorted { $0.key < $1.key }.map { "\($0.key) · \($0.value)" }
      .joined(separator: "\n")
    learningDetails = ""
    if recovery.fit != nil {
      learningDetails +=
        "\nPose estimates · \(recovery.estimates)/\(recovery.poseFrames)\nRecovered open-eye frames · \(recovery.recoveredFrames)/\(recovery.missingFrames)\nEdge disagreements · \(recovery.clippedFrames)"
      learningDetails +=
        "\nShifted pose · \(recovery.shiftedAccepted)/\(recovery.shiftedSeen)\nDistant pose · \(recovery.farAccepted)/\(recovery.farSeen)\nShort bridges · \(recovery.bridged) · handoffs · \(recovery.handoffs)\nSkipped gaps · stale \(recovery.stale) · rejected \(recovery.declined) · warming \(recovery.warming) · waiting \(recovery.waiting)\nNo valid eye input · \(recovery.invalidFrames)"
      learningDetails +=
        "\nEarly recovery frames · \(recovery.earlyFrames) · Successful sample retries · \(recovery.retries)\nRejected frames · \(recovery.rejectionSummary)"
    }
    learningDetails += "\n" + events
    let detail = "\(p.shortCount) short clicks · \(p.moveCount) moves"
    guard CACurrentMediaTime() - transformerTime < 1 else {
      learningStatus =
        "Waiting for eyes · \(p.rows.count + p.checks.count) accepted · \(detail)"
      return
    }
    let stage =
      recovery.outputFromPose && !opticalPause
      ? "Pose preview"
      : opticalPause
        ? "Reference only"
        : p.approved ? "Validated" : passive.fit == nil ? "Collecting" : "Checking"
    learningStatus =
      "GazeTR · \(stage) · \(p.rows.count) examples · \(p.checks.count) checks · \(detail)"
      + (active ? " · learning paused" : "")
  }
  func configurePassive() {
    flushLearning()
    loadedPassiveKey = learningAvailable ? passiveKey : nil
    learningDetails = ""
    passive = PassiveSession()
    recovery = PoseRecovery()
    transformerTime = 0
    validSince = CACurrentMediaTime()
    basePixel = nil
    cam.transformerEnabled(learningAvailable)
    if learningAvailable, let bytes = UserDefaults.standard.data(forKey: passiveKey),
      let p = try? JSONDecoder().decode(PassiveProfile.self, from: bytes),
      p.rows.count <= 84, p.checks.count <= 24, p.moveCount <= 48,
      (p.rows + p.checks).allSatisfy({ $0.features.vector.count == 42 })
    {
      passive.profile = p
      if p.fittedCount <= p.rows.count && p.fittedCount >= 24 {
        recovery.fit = PoseFit(Array(p.rows.prefix(p.fittedCount)), display.size)
        passive.fit = DifferentialFit(
          Array(p.rows.prefix(p.fittedCount)), display.size, moves: p.fittedMoves ?? [])
      }
    }
    updateLearningStatus()
  }
  func forgetPassive() {
    passive.dirty = false
    UserDefaults.standard.removeObject(forKey: passiveKey)
    configurePassive()
  }
  func trackMouse() {
    guard running, learning, !active, lesson == nil, index == nil, testPoint == nil,
      learningAvailable
    else { return }
    let t = CACurrentMediaTime()
    guard t - last < 0.16 else {
      passive.clearTransient()
      return
    }
    let p = cursor
    if NSApp.windows.contains(where: {
      $0.isVisible
        && $0.frame.contains(CGPoint(x: p.x, y: CGDisplayBounds(CGMainDisplayID()).height - p.y))
    }) {
      passive.interruptMouse("app window")
      return
    }
    let oldCount = passive.profile.fittedCount
    let oldChecks = passive.profile.checks.count
    if passive.mouse(
      t, p - display.origin, pressed: CGEventSource.buttonState(.hidSystemState, button: .left),
      size: display.size)
    {
      let p = passive.profile
      if p.fittedCount != oldCount || p.checks.count < oldChecks {
        recovery.interrupt()
        recovery.fit = PoseFit(Array(p.rows.prefix(p.fittedCount)), display.size)
      }
      flushLearning()
      updateLearningStatus()
    }
  }
  var key = "", deviceID = "", generation = 0
  var last = 0.0, lastHand = 0.0, started = 0.0
  var motion = Motion(), pinch = Pinch()
  var gaze: CGPoint?

  var correcting = false
  var originalErrors = [Double]()
  var dots: [CGPoint] {
    if combined {
      return [0, 1, 3, 5, 7, 9, 10, 11, 12].map { targets[$0] } + [CGPoint(x: 0.52, y: 0.39)]
    }
    return correcting ? [0, 1, 3, 5, 7, 9, 10, 11, 12, 13].map { targets[$0] } : targets
  }

  var overlay: NSWindow?
  var samples = [Eye](), training = [(Eye, CGPoint)](), errors = [Double]()
  var candidate: Model?
  var timer: Timer?
  var monitors = [Any]()
  var display = CGRect.zero
  var cursor: CGPoint { CGEvent(source: nil)?.location ?? .zero }
  init() {
    cam.deliverTransformer = { [weak self] id, t, features in
      DispatchQueue.main.async {
        guard let self, self.generation == id, self.learningAvailable,
          self.index == nil, self.lesson == nil, t >= self.validSince,
          CACurrentMediaTime() - t < 0.16
        else { return }
        guard let features else {
          self.learningStatus = "GazeTR unavailable · using existing profile"
          return
        }
        guard self.sample.opening >= self.stability.eyelid, !self.sample.multiple else { return }
        self.transformerTime = t
        if self.passive.frames.isEmpty { self.updateLearningStatus() }
        if !self.active && self.sample.iris != nil && self.sample.error == nil {
          self.recovery.observe(features, t, self.stability)
        }
        self.passive.observe(t, features, self.fix.suspended ? nil : self.basePixel)
      }
    }
    second.deliver = { [weak self] id, time, s, _ in
      DispatchQueue.main.async {
        guard let self, self.running, self.generation == id else { return }
        self.otherSample = s
        self.secondTime = time
      }
    }
    cam.deliver = { [weak self] id, time, s, img in
      DispatchQueue.main.async {
        guard let self, self.running, id == self.generation else { return }
        var input = s
        if !self.otherID.isEmpty {
          let fresh = abs(self.secondTime - time) < 0.12
          input.hand = fresh ? self.otherSample.hand : nil
          input.palmWidth = fresh ? self.otherSample.palmWidth : 0
          input.multipleHands = fresh && self.otherSample.multipleHands
          if !fresh && time - self.secondTime > 1 {
            input.error = "Second camera unavailable. Disable split tracking."
          }
        }
        input.resolveHands(previewGaze: !self.active && self.mode == .eye)
        if input.multipleHands && !self.active { self.pinch = Pinch() }
        self.receive(time, input, img)
      }
    }
    refresh()
    timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
      self?.tick()
    }
    let displayTimer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
      self?.trackMouse()
      self?.drawGaze()
    }
    refreshTimer = displayTimer
    RunLoop.main.add(displayTimer, forMode: .common)
    let handler: (NSEvent) -> Void = { [weak self] e in
      guard let self, !e.isARepeat else { return }
      if e.keyCode == 53
        && (self.lesson != nil || self.active || self.testPoint != nil || self.index != nil)
      {
        self.pause("Paused with Esc.")
      }
      if self.active && e.modifierFlags.contains([.control, .option]) && e.keyCode == 1 {
        self.toggleScroll()
      }
    }
    if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: handler) {
      monitors.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(
      matching: .keyDown,
      handler: {
        handler($0)
        return $0
      })
    {
      monitors.append(m)
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.stop() }
  }
  func refresh() {
    let now = NSScreen.screens
    let rects = now.map { CGDisplayBounds($0.number) }
    if rects != layout || screens.map({ $0.number }) != now.map({ $0.number }) {
      layout = rects
      screens = now
      if !now.contains(where: { $0.number == target }) { target = CGMainDisplayID() }
      if running {
        pause("Display layout changed.")
        display = .zero
      }
    }
    let list = Camera.devices()
    if list.map({ $0.uniqueID }) != devices.map({ $0.uniqueID }) { devices = list }
  }
  func tick() {
    refresh()
    flushLearning()
    if learningAvailable { updateLearningStatus() }
    let access = AXIsProcessTrusted()
    if access != trusted {
      trusted = access
      if !access { pause("Accessibility access lost.") }
    }
    guard running else { return }
    if (other?.uniqueID ?? "") != otherID || selected?.uniqueID != deviceID || display != screen() {
      start()
      return
    }
    if (lesson != nil || active || index != nil || testPoint != nil)
      && CGEventSource.keyState(.combinedSessionState, key: 53)
    {
      pause("Paused with Esc.")
    }
    if CACurrentMediaTime() - last > 1.4 && (active || index != nil || frame != nil) {
      pause("No fresh frames. Restart the camera.")
      sample = Sample()
      frame = nil
    }
  }
  var selected: AVCaptureDevice? {
    if !choice.isEmpty { return devices.first { $0.uniqueID == choice } }
    return devices.first { $0.localizedName.lowercased().contains("c922") } ?? devices.first {
      $0.deviceType == .external
    } ?? devices.first
  }
  func start() {
    pause("Checking camera…")
    guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
      AVCaptureDevice.requestAccess(for: .video) { ok in
        DispatchQueue.main.async {
          if ok {
            self.start()
          } else {
            self.message = "Allow Camera in System Settings → Privacy & Security."
          }
        }
      }
      return
    }
    refresh()
    generation += 1
    frame = nil
    sample = Sample()
    display = screen()
    let dev = selected
    running = dev != nil
    deviceID = dev?.uniqueID ?? ""
    name = dev?.localizedName ?? "Disconnected"
    key = "v1-\(deviceID)-\(target)-\(display.size)"
    loadProfile()
    previous = UserDefaults.standard.data(forKey: key).flatMap {
      try? JSONDecoder().decode(Model.self, from: $0)
    }
    otherID = dev == nil ? "" : other?.uniqueID ?? ""
    secondTime = 0
    otherSample = Sample()
    metrics = Metrics()
    stats = ""
    gain =
      UserDefaults.standard.object(forKey: key + otherID + "gain") as? Double
      ?? (display.width > 2500 ? 0.40 : 0.55)
    second.start(dev == nil ? nil : other, generation, handsOnly: true)
    cam.start(dev, generation, eyesOnly: !otherID.isEmpty)
    last = CACurrentMediaTime()
    message = running ? "Preview only. Pointer control is paused." : "Select an available camera."
  }
  func stop() {
    pause("Camera off.")
    running = false
    generation += 1
    second.start(nil, generation)
    cam.start(nil, generation)
    stats = ""
    frame = nil
    sample = Sample()
    name = "Camera off"
    configurePassive()
    dot = nil
  }
  func reset() {
    if active && pinch.dragging { post(.leftMouseUp) }
    pinch = Pinch()
    motion = Motion()
    lastHand = 0
    resetFocus()

    gaze = nil
    dot = nil
  }
  func pause(_ reason: String = "Paused.") {
    reset()
    lesson = nil
    burst = []
    lessonFrames = []
    testing = false
    testPoint = nil
    trials = []
    trial.trace = []

    paired = []
    captured = []
    training = []
    samples = []
    active = false
    scroll = false
    index = nil
    overlay?.orderOut(nil)
    overlay = nil
    message = reason
  }
  func enable() {
    guard running, trusted, CACurrentMediaTime() - last < 0.6 else { return }
    pause()
    active = true
    message = "Control on • Esc pauses"
  }
  func toggleScroll() {
    reset()
    scroll.toggle()
    message = scroll ? "Scroll on • ⌃⌥S to return" : "Pointer on • Esc pauses"
  }
  func calibrate(correct: Bool = false) {
    guard let display = monitor else { return }
    pause()
    paired = []
    captured = []
    training = []
    errors = []
    oldMisses = []
    horizontal = []
    baseline = []
    correcting = correct && model != nil
    originalErrors = []
    candidate = nil
    index = 0
    showOverlay(display)
    next()
  }
  @Published var box = CGPoint.zero
  @Published var goal = CGPoint.zero
  @Published var stage = 0
  @Published var holding = false
  @Published var feedback = ""
  var trials = [Trial]()
  var trial = Trial(origin: .zero, goal: .zero)
  var misses = [Double]()

  var targetTime = 0.0
  @Published var aiming = false

  var offset = CGPoint.zero
  func practice() {
    guard let display = monitor else { return }
    pause()
    stage = 0
    holding = false
    trials = []
    misses = []
    feedback = ""
    testPoint = location(CGPoint(x: 0.5, y: 0.5))
    setTarget()
    showOverlay(display)
  }
  func setTarget() {
    let points = [
      CGPoint(x: 0.35, y: 0.4), CGPoint(x: 0.68, y: 0.56), CGPoint(x: 0.52, y: 0.72),
      CGPoint(x: 0.28, y: 0.5), CGPoint(x: 0.62, y: 0.32), CGPoint(x: 0.5, y: 0.5),
    ]
    goal = location(points[stage])
    targetTime = CACurrentMediaTime()
    aiming = mode != .hand && model != nil
    lastHand = 0
    resetFocus()

    gaze = nil

    trial = Trial(origin: testPoint!, goal: goal)
    motion = Motion()
    if stage == 4 { box = goal }
  }
  func practiceFrame(_ s: Sample, _ t: Double) {
    guard var p = testPoint else { return }
    let h = s.multiple || s.error != nil ? nil : s.hand
    if mode == .blend && model != nil && h == nil && t - lastHand > 0.6 && !holding {
      aiming = true
    }
    if h != nil { lastHand = t }
    if aiming && mode == .blend {
      if opticalPause && gaze != nil { return }
      if t - targetTime < 0.5 { return }
      if let gaze {
        p = location(gaze).clipped(screen())
        testPoint = p
        trial = Trial(origin: p, goal: goal)
        if let h, h.pinch * pinchMultiplier > 0.53, pinchMultiplier > 1 || h.secondary > 0.53 {
          aiming = false
          motion = Motion()
          feedback = "Palm steering · lower hand to aim again"
        }
      } else if h != nil {
        aiming = false
        feedback = "Gaze unavailable · palm steering"
      }
      if aiming { return }
    }
    if mode == .eye && gaze == nil {
      pinch = Pinch()
      if holding {
        holding = false
        stage = 4
        setTarget()
      }
      return
    }
    let action = pinch.update(h, t, scale: pinchMultiplier)
    message =
      "Practice · step \(stage+1) · \(misses.count) clicks · "
      + (holding
        ? "Dragging" : pinch.freeze ? "Pinching" : pinch.ready ? "Ready" : "Spread fingers")
    if h == nil && holding {
      holding = false
      stage = 4
      setTarget()
      feedback = "Tracking lost. Grab the window again."
    }
    if mode == .eye {
      // The display timer updates the practice pointer. A pinch uses the last visible position.
    } else if let hand = h, action == nil, !pinch.freeze {
      p = (p + motion.delta(hand, gain: gain * screen().width)).clipped(screen())
      testPoint = p
      if holding { box = p + offset }
      if stage < 4 { trial.trace.append(hand) }
    } else {
      motion = Motion()
      if stage < 4 { trial.trace.append(nil) }
    }
    if trial.trace.count > 1800 { trial = Trial(origin: p, goal: goal) }
    if stage < 4 && action == .left {
      let miss = (p - goal).length
      feedback = "Last click \(Int(miss)) pt from center"
      misses.append(miss)
      guard miss <= 42 else { return }
      trials.append(trial)
      stage += 1
      setTarget()
    } else if stage == 4 && action == .down && abs(p.x - box.x) < 105 && abs(p.y - box.y) < 56 {
      holding = true
      offset = box - p
      stage = 5
      setTarget()
    } else if stage == 5 && action == .up && holding {
      holding = false
      if (box - goal).length > 60 {
        stage = 4
        goal = box
        feedback = "Try dragging closer to the ring."
        return
      }
      if mode == .eye {
        pause("Gaze practice · 4 hits in \(misses.count) clicks · drag passed")
        return
      }
      let r = screen()
      func score(_ value: Double) -> Double {
        trials.map { $0.miss(value, r) }.reduce(0, +) / Double(trials.count)
      }
      let best =
        [gain, gain * 0.94, gain * 1.06].filter { (0.12...1.3).contains($0) }.min {
          score($0) < score($1)
        } ?? gain
      let before = score(gain)
      let after = score(best)
      if before - after > 3 { gain = best }
      pause(
        "4 hits in \(misses.count) clicks · median \(Int(median(misses))) pt · drag passed · replay \(Int(before)) → \(Int(score(gain))) pt mean · gain \(String(format:"%.2f",gain))"
      )
    }
  }
  func showOverlay(_ display: NSScreen) {
    let win = TargetWindow(
      contentRect: display.frame, styleMask: .borderless, backing: .buffered, defer: false)
    win.level = .screenSaver
    win.isReleasedWhenClosed = false
    win.contentView = NSHostingView(rootView: Calibration(driver: self))
    win.setFrame(display.frame, display: true)
    win.makeKeyAndOrderFront(nil)
    win.orderFrontRegardless()
    overlay = win
  }
  func next() {
    captured = []
    blendStart = CACurrentMediaTime()
    baseline = []
    started = CACurrentMediaTime()
    samples = []
    progress = 0
  }
  func collect(_ eye: Eye?, _ t: Double, _ i: Int) {
    guard let eye else {
      if t - lastEye > 0.35 { next() }
      return
    }
    lastEye = t
    let elapsed = t - started
    progress = min(1, max(0, elapsed / 2))
    if elapsed > 0.95 { samples.append(eye) }
    guard elapsed >= 2 && samples.count >= 8 else { return }
    let e = typical(samples)
    if correcting && i < 5 {
      training.append((e, dots[i]))
      if i == 4, var adjusted = model {
        adjusted.alignment = nil
        let pairs = training.compactMap { eye, target in adjusted.predict(eye).map { ($0, target) }
        }
        guard pairs.count == 5 else {
          pause("Inconsistent gaze. Kept the saved calibration.")
          return
        }
        adjusted.alignment = Alignment(pairs)
        candidate = adjusted
      }
    } else if !correcting && i < 9 {
      training.append((e, targets[i]))
      if i == 8 {
        candidate = useIris ? Model.tuned(training, size: screen().size) : Model(training)
      }
    } else {
      guard let p = candidate?.predict(e) else {
        pause("Couldn’t verify gaze. Keep your position steady and retry.")
        return
      }
      if correcting {
        guard let old = model?.predict(e) else {
          pause("Couldn’t compare gaze. Kept the saved calibration.")
          return
        }
        originalErrors.append((location(old) - location(dots[i])).length)
      }
      horizontal.append(location(p).x - location(dots[i]).x)
      if useIris && baseline.count >= 5, let old = previous?.predict(typical(baseline)) {
        oldMisses.append((location(old) - location(dots[i])).length)
      }
      errors.append((location(p) - location(dots[i])).length)
    }
    if i + 1 < dots.count {
      index = i + 1
      next()
      return
    }
    guard var fit = candidate else { return }
    fit.error = median(errors)
    fit.worst = errors.max()
    guard median(errors) < screen().width * 0.2 else {
      pause(
        "Gaze error too high (\(Int(median(errors))) pt median). Try better lighting or hand only.")
      return
    }
    if correcting
      && (median(errors) + 3 >= median(originalErrors) || errors.max()! > originalErrors.max()!)
    {
      pause(
        "Kept prior calibration · median \(Int(median(originalErrors))) pt vs \(Int(median(errors))) pt proposed · worst \(Int(originalErrors.max()!)) vs \(Int(errors.max()!)) pt"
      )
      return
    }
    stability = Stability()
    saveStability()
    model = fit
    setTrim(0)
    report = "Horizontal bias " + String(Int(median(horizontal))) + " pt"
    if oldMisses.count == 5 {
      report += " · Vision median " + String(Int(median(oldMisses))) + " pt"
    }
    if useIris, let strength = fit.penalty { report += " · λ " + String(strength) }
    UserDefaults.standard.set(report, forKey: profileKey + "-result")
    UserDefaults.standard.set(try? JSONEncoder().encode(fit), forKey: profileKey)
    pause(
      correcting
        ? "Correction saved · median \(Int(median(originalErrors))) → \(Int(median(errors))) pt"
        : "Calibration saved. Check the gaze dot before enabling.")
  }
  func post(_ type: CGEventType, _ position: CGPoint? = nil) {
    let right = type == .rightMouseDown || type == .rightMouseUp
    let event = CGEvent(
      mouseEventSource: nil, mouseType: type, mouseCursorPosition: position ?? cursor,
      mouseButton: right ? .right : .left)
    if type != .mouseMoved && type != .leftMouseDragged {
      event?.setIntegerValueField(.mouseEventClickState, value: 1)
    }
    event?.post(tap: .cghidEventTap)
  }
  func receive(_ t: Double, _ incoming: Sample, _ image: CGImage?) {
    var s = incoming
    if useIris { s.eye = incoming.iris }
    if combined { s.eye = incoming.eye ?? incoming.iris }
    guard CACurrentMediaTime() - t < 0.45 else { return }
    if t - last > 0.48 {
      if holding && testPoint != nil { pause("Practice stopped after frame loss.") }
      reset()
      if index != nil { next() }
    }
    last = t
    if let line = metrics.add(t, s, CACurrentMediaTime() - t) { stats = line }
    sample = s
    if let image { frame = image }
    if let iris = incoming.iris, !incoming.multiple, let im = irisModel {
      seatStats.append((im.width / iris.width, iris.vector[4], iris.vector[5]))
      if seatStats.count >= 20 {
        seat =
          "Distance ≈ \(Int(100*median(seatStats.map{$0.0})))% of iris setup · Eye midpoint \(Int(100*median(seatStats.map{$0.1})))% across, \(Int(100*median(seatStats.map{$0.2})))% down camera frame"
        seatStats = []
      }
    }
    if let i = index {
      if combined {
        combineFrame(incoming, t, i)
        return
      }
      if useIris && !s.multiple && t - started > 0.95 && s.eye != nil, let old = incoming.eye {
        baseline.append(old)
      }
      collect(s.multiple ? nil : s.eye, t, i)
      return
    }
    let valid = !s.multiple && s.error == nil
    var raw: CGPoint?
    if valid {
      if combined {
        // Do not switch mappings during blinks or landmark dropouts.
        if let seat = stability.seat, let a = incoming.eye, let b = incoming.iris, let v = previous,
          let i = irisModel, let mix
        {
          raw = seat.map(a, b, v, i, mix)
        } else if let a = incoming.eye, let b = incoming.iris, let v = previous?.predict(a),
          let i = irisModel?.predict(b)
        {
          raw = mix?.predict(v, i)
        }
      } else if let eye = s.eye {
        raw = model?.predict(eye)
      }
    }
    let reading = GazeReading(t: t, point: raw, opening: incoming.opening)
    if lesson != nil {
      lessonFrame(reading, incoming)
      return
    }
    let stabilized = fix.sample(reading, stability, display.size)
    opticalPause = fix.suspended
    gaze = stabilized.map { stability.corrected(unit($0, display.size), display.size) }.map {
      shiftGaze($0, cm: trim, mm: mm)
    }
    basePixel = gaze.map { pixels($0, display.size) }
    if learningAvailable {
      if !valid || incoming.iris == nil || incoming.opening < stability.eyelid {
        validSince = t + 0.001
        passive.loseEyes()
      } else if !opticalPause, let basePixel, let anchor = fix.anchor {
        gaze = unit(passive.adjusted(basePixel, anchor: anchor, time: t), display.size)
      }
    }
    // Preview/practice only. The original model remains the source for validation,
    // calibration, and desktop control. A stale recovery stream freezes the preview
    // until either the primary has been reliable for 450 ms or fresh gaze returns.
    if learningAvailable && !active && recovery.fit != nil {
      let open = valid && incoming.iris != nil && incoming.opening >= stability.eyelid
      let edge = raw.map { $0.x <= 0 || $0.y <= 0 || $0.x >= 1 || $0.y >= 1 } ?? false
      let backup = recovery.select(
        t, primary: fix.suspended ? nil : basePixel, clipped: edge, valid: open)
      if let backup {
        gaze = unit(backup, display.size)
        opticalPause = false
      } else if recovery.usingPose {
        opticalPause = true
      }
    }
    aimPixel = gaze.map { pixels($0, display.size) }
    dot = gaze
    if testing {
      observeTest(reading, s.hand)
      return
    }
    if opticalPause && mode == .eye && !scroll {
      if !pinch.dragging { pinch = Pinch() }
      if gaze != nil && valid && (!pinch.dragging || (s.hand?.pinch ?? 1) * pinchMultiplier < 0.49)
      {
        return
      }
      if active && pinch.dragging { post(.leftMouseUp) }
      pinch = Pinch()
      aimPixel = nil
      smooth = SmoothPointer()
      if testPoint != nil && holding {
        holding = false
        stage = 4
        setTarget()
      }
      return
    }
    if testPoint != nil {
      practiceFrame(s, t)
      return
    }
    if s.multiple || s.error != nil {
      reset()
      return
    }
    guard active else { return }
    let h = s.hand
    let returning = t - lastHand > 0.65
    if h != nil { lastHand = t }
    if mode == .eye && !scroll && gaze == nil {
      reset()
      return
    }
    let action = pinch.update(scroll ? nil : h, t, scale: pinchMultiplier)
    switch action {
    case .left:
      post(.leftMouseDown)
      post(.leftMouseUp)
    case .right:
      post(.rightMouseDown)
      post(.rightMouseUp)
    case .down: post(.leftMouseDown)
    case .up: post(.leftMouseUp)
    case nil: break
    }
    if action != nil || pinch.freeze {
      motion = Motion()
      return
    }
    if mode == .eye && !scroll { return }
    guard let h else {
      motion = Motion()
      return
    }
    if returning && mode == .blend && !scroll && !opticalPause, let gaze,
      h.pinch * pinchMultiplier > 0.53,
      pinchMultiplier > 1 || h.secondary > 0.53
    {
      post(.mouseMoved, location(gaze).clipped(screen()))
    }
    let delta = motion.delta(
      h, gain: gain * (layout.first(where: { $0.contains(cursor) })?.width ?? screen().width))
    if scroll {
      if abs(delta.y) > 1 {
        CGEvent(
          scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
          wheel1: Int32(max(-110, min(110, -delta.y))), wheel2: 0, wheel3: 0)?.post(
            tap: .cghidEventTap)
      }
    } else if delta.length > 0.2 {
      post(
        pinch.dragging ? .leftMouseDragged : .mouseMoved,
        desktopPoint(cursor + delta, bounds: layout))
    }
  }
}
