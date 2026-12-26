import Foundation

@main struct LeanTests {
  static func main() {
    var lean = Lean()
    var t = 0.0
    func feed(_ mm: Double?, _ frames: Int) {
      for _ in 0..<frames {
        t += 0.04
        lean.update(mm, time: t)
      }
    }
    feed(4, 20)
    precondition(lean.scale == 1 && lean.locked)
    feed(165, 30)
    precondition(lean.scale > 1.24 && lean.scale < 1.26)
    let peak = lean.scale
    feed(nil, 50)
    precondition(!lean.locked && lean.scale == peak)
    feed(-150, 2)
    precondition(lean.scale == peak)
    feed(-150, 1)
    precondition(lean.locked && peak - lean.scale < 0.03)
    feed(-300, 40)
    precondition(abs(lean.scale - 0.80) < 0.001)
    feed(0, 30)
    precondition(abs(lean.scale - 1) < 0.001)
    for _ in 0..<30 {
      t += 0.04
      lean.updateExpansion(1.1, time: t)
    }
    precondition(abs(lean.scale - 1.102) < 0.001)
    t += 0.04
    lean.updateExpansion(1.78, time: t)
    precondition(abs(lean.scale - 1.102) < 0.002)
    let held = lean.scale
    precondition(lean.disparity(enabled: false) == 0)
    precondition(lean.disparity(enabled: true) > 6 && lean.scale == held)
    print("A/B disparity toggles independently of scale")
    lean.updateExpansion(nil, time: t + 1)
    precondition(!lean.locked && held == lean.scale)
    for _ in 0..<40 {
      t += 0.04
      lean.updateExpansion(0.9, time: t + 1)
    }
    precondition(abs(lean.scale - 0.898) < 0.001)
    for gain in [2.0, 4.0, 6.0] {
      var trial = Lean()
      for frame in 0..<40 {
        trial.updateExpansion(1.003, time: Double(frame) / 25, sensitivity: gain)
      }
      precondition(trial.scale == 1)
      for frame in 40..<90 {
        trial.updateExpansion(1.04, time: Double(frame) / 25, sensitivity: gain)
      }
      print("Gain", gain, "at 4% image expansion", trial.scale)
      precondition(abs(trial.scale - (1 + 0.036 * 1.1 * gain - 0.008)) < 0.001)
      for frame in 90..<140 {
        trial.updateExpansion(1.21, time: Double(frame) / 25, sensitivity: gain)
      }
      precondition(trial.scale <= 1.42)
      precondition(trial.disparity(enabled: true) <= 13.2)
      precondition(1250 * trial.scale + 2 * trial.disparity(enabled: true) < 1850)
      precondition(660 * trial.scale < 970)
      for frame in 140..<200 {
        trial.updateExpansion(1, time: Double(frame) / 25, sensitivity: gain)
      }
      precondition(abs(trial.scale - 1) < 0.001)
    }
    print("Tag and markerless zoom, tracking loss, jitter, bounds and recovery passed")
  }
}
