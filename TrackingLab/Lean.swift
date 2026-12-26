import Foundation

struct Lean {
  private(set) var scale = 1.0
  private(set) var locked = false
  func disparity(enabled: Bool) -> Double {
    enabled ? min(13.2, 6 + 36 * (scale - 1)) : 0
  }
  private var valid = 0
  private var lastTime: Double?

  private var recent = [Double]()
  private var stableScale = 1.0

  mutating func updateExpansion(
    _ expansion: Double?, time: Double, sensitivity: Double = 1, smoothing: Double = 1
  ) {
    guard let expansion, expansion.isFinite else {
      recent.removeAll(keepingCapacity: true)
      updateTarget(nil, time: time)
      return
    }
    if let lastTime, time - lastTime > 0.3 { recent.removeAll(keepingCapacity: true) }
    recent.append(expansion)
    if recent.count > 5 { recent.removeFirst() }
    // Amplify small forward leans without amplifying lean-back or rest noise.
    func response(_ value: Double) -> Double {
      guard sensitivity > 1 && value > 1 else { return 1 + (value - 1) * 1.1 }
      return 1 + max(0, value - 1.004) * 1.1 * sensitivity
    }
    // Use a shorter window only when two successive readings support a move.
    let moving =
      recent.count >= 3
      && recent.suffix(2).allSatisfy {
        abs(response($0) - stableScale) > 0.024
      }
    let window = moving ? recent.suffix(3) : recent.suffix(5)
    let middle = window.sorted()[window.count / 2]
    let target = min(sensitivity > 1 ? 1.42 : 1.20, max(0.85, response(middle)))
    if abs(target - 1) < 0.012 {
      stableScale = 1
    } else if abs(target - stableScale) > 0.015 {
      stableScale = target + (target > stableScale ? -0.008 : 0.008)
    }
    let blend = min(1, max(0, (abs(stableScale - scale) - 0.012) / 0.045))
    updateTarget(
      stableScale, time: time, response: (0.16 - 0.085 * blend) * max(0.25, smoothing),
      speed: 0.32 + 0.35 * blend)
  }
  mutating func update(_ forward: Double?, time: Double) {
    let target = forward.map { value in
      let movement = max(0, abs(value) - 6) * (value < 0 ? -1.0 : 1)
      return 800 / (800 - min(200, max(-200, movement)))
    }
    updateTarget(target, time: time)
  }
  private mutating func updateTarget(
    _ target: Double?, time: Double, response: Double = 0.085, speed: Double = 0.72
  ) {
    defer { lastTime = time }
    guard let target, target.isFinite else {
      locked = false
      valid = 0
      return
    }
    if let lastTime, time - lastTime > 0.3 { valid = 0 }
    valid += 1
    locked = valid >= 3
    guard locked else { return }
    let delta = min(0.08, max(0, time - (lastTime ?? time)))
    let step = (target - scale) * (1 - exp(-delta / response))
    scale += max(-delta * speed, min(delta * speed, step))
  }
}
