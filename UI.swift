import AVFoundation
import SwiftUI

struct FocusOverlay: View {
  @ObservedObject var d: Driver
  var body: some View {
    GeometryReader { geo in
      let size = geo.size
      let picking = d.lesson == .choose
      let editing = d.lesson == .adjust
      let auto = d.lesson == .focus
      ZStack {
        Color(red: 0.065, green: 0.086, blue: 0.119)
        if picking {
          ForEach(0..<5, id: \.self) { x in
            ForEach(0..<3, id: \.self) { y in
              Circle().stroke(.white.opacity(0.38), lineWidth: 1).frame(width: 22, height: 22)
                .position(
                  x: (Double(x) + 0.5) * size.width / 5, y: (Double(y) + 0.5) * size.height / 3)
            }
          }
        } else {
          Circle().stroke(.white.opacity(0.32), lineWidth: 2).frame(width: 58, height: 58)
            .overlay(
              Circle().trim(from: 0, to: d.progress).stroke(.mint, lineWidth: 3).rotationEffect(
                .degrees(-90))
            )
            .overlay(Circle().fill(.white).frame(width: 9, height: 9))
            .position(pixels(d.mark, size))
        }
        if editing {
          Circle().stroke(.orange, lineWidth: 2).frame(width: 22, height: 22).position(
            pixels(d.stability.corrected(d.estimate, size), size))
          Circle().fill(.mint).frame(width: 13, height: 13).position(pixels(d.intended, size))
        }
        Color.clear.contentShape(Rectangle()).gesture(
          DragGesture(minimumDistance: 0).onChanged { v in
            if editing { d.place(unit(v.location, size)) }
          }.onEnded { v in d.place(unit(v.location, size)) })
        VStack(spacing: 12) {
          Text(
            picking
              ? "Click anywhere you want to improve"
              : editing
                ? "Move the mint dot to where you were looking"
                : auto ? "Watch the center dot. Blink normally." : "Keep looking at the white dot"
          ).font(.title2.bold())
          Text(
            picking
              ? "Use your trackpad, then keep looking at the spot."
              : editing
                ? "Orange marks the estimate. Click or drag to place the correction."
                : "Keep your normal posture. Pointer control is paused."
          ).foregroundStyle(.secondary)
          Spacer()
          if editing {
            HStack {
              Button("Use white target") { d.intended = d.mark }
              Button("Save correction") { d.commitPoint() }.buttonStyle(.borderedProminent)
            }.controlSize(.large)
          }
          Button("Cancel · Esc") { d.pause() }
        }.padding(38).foregroundStyle(.white)
      }.preferredColorScheme(.dark)
    }
  }
}
struct Calibration: View {
  @ObservedObject var driver: Driver
  var body: some View {
    GeometryReader { geo in
      ZStack {
        Color(red: 0.09, green: 0.12, blue: 0.16)
        if driver.lesson != nil { FocusOverlay(d: driver) }
        if driver.testing {
          VStack(spacing: 6) {
            Text(
              "Look at the ring and pinch once, even if you miss. Open your hand between clicks."
            ).font(.title3.bold())
            Text(
              "Click test · \(driver.testStep+1) of \(driver.testLocations.count)  ·  "
                + (driver.opticalPause
                  ? "Gaze paused"
                  : driver.sample.hand == nil
                    ? "Show your open palm"
                    : driver.pinch.freeze
                      ? "Pinching" : driver.pinch.ready ? "Ready" : "Spread fingers"))
            Spacer()
            Button("End test · Esc") { driver.pause() }
          }.padding(16).foregroundStyle(.white)
          Circle().stroke(.white.opacity(0.25), lineWidth: 2).frame(width: 84, height: 84)
            .overlay(
              Circle().trim(from: 0, to: 1 - driver.progress).stroke(.mint, lineWidth: 4)
                .rotationEffect(.degrees(-90))
            )
            .overlay(Circle().fill(.mint).frame(width: 8, height: 8))
            .position(driver.goal - driver.display.origin)
          if let p = driver.testPoint, driver.dot != nil {
            Circle().fill(.white).frame(width: 14, height: 14).shadow(radius: 4).position(
              p - driver.display.origin)
          }
        } else if let pointer = driver.testPoint {
          let origin = driver.screen().origin
          VStack(spacing: 10) {
            Text(
              driver.stage < 4 && driver.mode == .eye
                ? "Look at the ring and pinch to click · \(driver.stage+1)/4"
                : driver.stage < 4
                  ? "Look at the ring, steer the white dot with your palm, then pinch and release to click · \(driver.stage+1)/4"
                  : driver.holding
                    ? "Keep pinching. Drag the window to the ring and release."
                    : "Move onto the window and hold a pinch to grab it."
            )
            .font(.title2)
            Text(
              driver.aiming
                ? (driver.dot == nil
                  ? "Gaze unavailable · face the camera"
                  : driver.mode == .eye
                    ? (driver.opticalPause ? "Holding through tracking gap" : "Following gaze")
                    : "Following gaze · raise your open palm for fine control")
                : driver.sample.hand == nil ? "Show one open palm and fingertips" : driver.feedback)
            Spacer()
            Text(driver.stats)
            Button("End practice · Esc") { driver.pause() }
          }.foregroundStyle(.white).padding(30)
          if driver.stage != 4 {
            Circle().stroke(.mint, lineWidth: 4).frame(
              width: driver.holding ? 120 : 84, height: driver.holding ? 120 : 84
            ).overlay(Circle().fill(.mint).frame(width: 8, height: 8)).position(
              driver.goal - origin)
          }
          if driver.stage >= 4 {
            RoundedRectangle(cornerRadius: 14).fill(.blue.opacity(0.65)).frame(
              width: 210, height: 112
            ).overlay(
              Text(driver.holding ? "Release inside ring" : "Hold pinch here").foregroundStyle(
                .white)
            ).position(driver.box - origin)
          }
          Circle().fill(.white).frame(width: 18, height: 18).shadow(radius: 4).position(
            pointer - origin
          ).opacity(driver.aiming && driver.dot == nil ? 0 : 1)
        }
        if let i = driver.index {
          let p = driver.dots[i]
          Circle().stroke(.white.opacity(0.35), lineWidth: 3).frame(width: 48, height: 48)
            .overlay(
              Circle().trim(from: 0, to: driver.progress).stroke(.mint, lineWidth: 4)
                .rotationEffect(.degrees(-90))
            )
            .overlay(Circle().fill(.white).frame(width: 9, height: 9))
            .position(x: p.x * geo.size.width, y: p.y * geo.size.height)
          VStack {
            Spacer()
            Text(
              driver.sample.eye == nil || driver.sample.multiple
                ? "Keep one face and both eyes in view"
                : "Look at the dot   •   \(i+1) / \(driver.dots.count)")
            Button("Cancel  ·  Esc") { driver.pause() }.buttonStyle(.plain).foregroundStyle(.mint)
          }.padding(.bottom, 16).foregroundStyle(.white)
        }
      }
    }.ignoresSafeArea()
  }
}
struct Panel: View {
  @ObservedObject var d: Driver
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Reach").font(.system(size: 28, weight: .bold, design: .rounded))
        Spacer()
        Circle().fill(d.active ? .green : d.running ? .orange : .gray).frame(width: 9, height: 9)
        Text(d.active ? "LIVE" : d.running ? "PREVIEW" : "OFF").font(.caption.bold())
        Button(d.running ? "Stop camera" : "Start camera") {
          if d.running { d.stop() } else { d.start() }
        }
      }
      HStack {
        Picker("Camera", selection: $d.choice) {
          Text("Automatic · prefer external").tag("")
          ForEach(d.devices, id: \.uniqueID) { dev in Text(dev.localizedName).tag(dev.uniqueID) }
          if !d.choice.isEmpty && !d.devices.contains(where: { $0.uniqueID == d.choice }) {
            Text("Disconnected").tag(d.choice)
          }
        }.onChange(of: d.choice) { _, v in
          UserDefaults.standard.set(v, forKey: "camera")
          if d.running { d.start() }
        }
        if d.running { Button("Restart") { d.start() } }
      }
      HStack {
        Picker("Gaze display", selection: $d.target) {
          ForEach(d.screens, id: \.number) { screen in Text(screen.localizedName).tag(screen.number)
          }
        }.onChange(of: d.target) { _, v in
          UserDefaults.standard.set(Int(v), forKey: "target")
          if d.running { d.start() }
        }
        Toggle("Other camera for hand", isOn: $d.dual).disabled(d.devices.count < 2 && !d.dual)
          .onChange(of: d.dual) { _, v in
            UserDefaults.standard.set(v, forKey: "dual")
            if d.running { d.start() }
          }
      }
      HStack {
        Picker("Tracker", selection: $d.tracker) {
          Text("Combined").tag(0)
          Text("Iris + head").tag(1)
          Text("Vision").tag(2)
        }.pickerStyle(.segmented).frame(width: 355).disabled(d.active).onChange(of: d.tracker) {
          _, _ in if d.running { d.loadProfile() }
        }
        if d.running && d.mm > 0 {
          Stepper(
            "Horizontal \(d.trim,specifier:"%+.1f") cm",
            value: Binding(get: { d.trim }, set: { d.setTrim($0) }), in: -20...20, step: 0.5)
          Button("Reset") { d.setTrim(0) }
        }
      }
      HStack {
        Toggle("Passive learning", isOn: $d.learning).disabled(d.active)
          .onChange(of: d.learning) { _, v in
            UserDefaults.standard.set(!v, forKey: "disablePassiveLG")
            d.configurePassive()
          }
          .help(
            "Learn from steady mouse stops and clicks in preview. Only numerical examples and aggregate counters are saved."
          )
        Text(d.learningStatus).font(.caption).lineLimit(3)
          .help(d.learningDetails.isEmpty ? "Waiting for mouse activity" : d.learningDetails)
        Spacer()
        Button("Forget learning") { d.forgetPassive() }.disabled(!d.supported || d.active)
      }
      if d.running && d.model != nil {
        HStack {
          Button("Steady gaze · 9 s") { d.beginLesson(.focus) }.buttonStyle(.borderedProminent)
          Button("Correct a point") { d.beginLesson(.choose) }
          Button("Undo correction") { d.undoPoint() }.disabled(d.stability.corrections.isEmpty)
          Spacer()
          Text(d.opticalPause ? "Holding" : "Tracking").font(.caption)
        }.disabled(d.active)
        if !d.stability.result.isEmpty { Text(d.stability.result).font(.caption.monospacedDigit()) }
      }
      if d.combined && d.running && !d.seat.isEmpty { Text(d.seat).font(.caption) }
      if !d.report.isEmpty && d.running { Text("Earlier calibration · " + d.report).font(.caption) }
      if d.running {
        Text(d.stats + "  " + (d.other?.localizedName ?? "")).font(.caption.monospacedDigit())
      }
      HStack(alignment: .top, spacing: 18) {
        VStack(alignment: .leading, spacing: 8) {
          ZStack {
            Color.black.opacity(0.85)
            if let f = d.frame {
              Image(decorative: f, scale: 1).resizable().scaledToFit()
            } else {
              Image(systemName: "video").font(.largeTitle).foregroundStyle(.gray)
            }
            if let dot = d.dot {
              Circle().stroke(.mint, lineWidth: 3).frame(width: 20, height: 20).position(
                x: dot.x * 384, y: dot.y * 216)
            }
          }.frame(width: 384, height: 216).clipShape(RoundedRectangle(cornerRadius: 12))
          Text(d.name).font(.headline)
          Text(
            d.sample.multiple
              ? (d.sample.multipleHands
                ? "Ambiguous input · control paused" : "Multiple faces · gaze paused")
              : d.sample.error
                ?? "Face \(Int(d.sample.faceWidth)) px  ·  Palm \(Int(d.sample.palmWidth)) px")
          Text(
            d.sample.eye == nil
              ? "Eyes unclear · face the light or move the camera closer"
              : d.dot == nil && d.model != nil
                ? (d.learningAvailable
                  ? "Combined gaze paused · learning can continue"
                  : "Gaze outside calibration · return to your seat") : "Eyes visible"
          ).foregroundStyle(.secondary)
          Text(
            d.sample.multipleHands
              ? "Multiple hands · gestures paused"
              : d.sample.hand == nil ? "Show your palm and fingertips" : "Hand visible"
          )
          .foregroundStyle(.secondary)
        }.frame(width: 384, alignment: .leading)
        VStack(alignment: .leading, spacing: 12) {
          Text("Pointer").font(.headline)
          Picker("Mode", selection: $d.mode) {
            ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
          }.labelsHidden().disabled(d.active)
          if d.pinchScale > 1 {
            Toggle(
              "Custom pinch",
              isOn: Binding(
                get: { d.customPinch },
                set: { v in
                  d.customPinch = v
                  UserDefaults.standard.set(!v, forKey: d.stableKey + "-defaultPinch")
                  d.pinch = Pinch()
                })
            ).disabled(d.active)
          }
          Text("Hand sensitivity")
          Slider(value: $d.gain, in: 0.12...1.3).onChange(of: d.gain) { _, v in
            if d.running { UserDefaults.standard.set(v, forKey: d.key + d.otherID + "gain") }
          }
          Button("Quick pinch test · 3 rings") { d.clickTest(short: true) }.disabled(
            !d.running || d.active || d.model == nil)
          Button("Test clicks across display") { d.clickTest() }.disabled(
            !d.running || d.active || d.model == nil)
          if !d.summary.isEmpty { Text(d.summary).font(.caption) }
          Button("Practice clicks & drag") { d.practice() }.disabled(
            !d.running || d.active || (d.mode != .hand && d.model == nil))
          Divider()
          if d.combined {
            Text(d.mixLabel).font(.headline)
            Button("Check both · 16 seconds") { d.calibrate() }.disabled(
              !d.running || d.active || d.mix == nil)
            Text(
              d.mix == nil
                ? "Choose Vision or Iris to calibrate missing profiles."
                : d.blendDetail.isEmpty
                  ? "Both profiles loaded. Look at ten dots once to compare." : d.blendDetail
            ).fixedSize(horizontal: false, vertical: true)
          } else {
            Button(d.useIris ? "Calibrate iris" : "Calibrate gaze") { d.calibrate() }.disabled(
              !d.running || d.active || d.sample.eye == nil || d.sample.multiple)
            if let m = d.model, let error = m.error, let worst = m.worst {
              Button("Correct gaze offset · 10 dots") { d.calibrate(correct: true) }.disabled(
                !d.running || d.active || d.sample.eye == nil || d.sample.multiple)
              Text("Gaze error across 5 targets\nMedian \(Int(error)) pt · Worst \(Int(worst)) pt")
              Text("Mint ring shows estimated screen position.").foregroundStyle(.secondary)
            } else {
              Text("Sit where you work. Follow each dot with your eyes and keep your head steady.")
                .foregroundStyle(.secondary)
            }
          }
          if !d.trusted {
            Button("Allow Accessibility…") {
              let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
              _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
            }
          }
        }.frame(width: 240, alignment: .leading)
      }
      Divider()
      Text(
        "Move your palm to steer. Pinch thumb and index briefly to click, or hold to drag. Pinch thumb and middle finger for a right click. Spread fingers between gestures."
      ).fixedSize(horizontal: false, vertical: true)
      Text(
        d.mode == .blend
          ? "Look at a target, then bring an open hand into view. Lower it for a second to aim again."
          : d.mode == .eye
            ? "Gaze moves the pointer continuously. Use pinches to click."
            : "Lower your hand to reposition it. Press ⌃⌥S to switch scrolling on or off."
      ).foregroundStyle(.secondary)
      HStack {
        Text(d.message).font(.callout).fixedSize(horizontal: false, vertical: true)
        Spacer()
        if d.active { Button(d.scroll ? "Pointer" : "Scroll") { d.toggleScroll() } }
        Button(d.active ? "Pause  ·  Esc" : "Enable control") {
          if d.active { d.pause() } else { d.enable() }
        }.buttonStyle(.borderedProminent).tint(d.active ? .red : .accentColor)
          .disabled(
            !d.active
              && (!d.trusted || !d.running || d.sample.multiple || (d.mode != .hand && d.dot == nil)
                || (d.mode == .hand && d.sample.hand == nil))
          )
      }
    }.padding(24).frame(width: 690)
  }
}
class Delegate: NSObject, NSApplicationDelegate {
  var driver: Driver?
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationWillTerminate(_ notification: Notification) { driver?.stop() }
}
@main struct Reach: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  @StateObject var driver = Driver()
  var body: some Scene {
    Window("Reach Pointer", id: "reach") {
      Panel(d: driver).onAppear {
        delegate.driver = driver
        NSApp.activate(ignoringOtherApps: true)
      }.onDisappear { driver.stop() }
    }.windowResizability(.contentSize)
  }
}
