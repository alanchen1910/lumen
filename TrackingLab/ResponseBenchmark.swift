import Foundation

@main struct Bench {
  static func main() {
    var filter = Lean()
    var time = 0.0
    func feed(_ expansion: Double) -> Double {
      time += 0.04
      filter.updateExpansion(expansion, time: time)
      return filter.scale
    }
    for _ in 0..<20 { _ = feed(1) }
    var halfway = 0
    for i in 1...40 {
      if feed(1.10) >= 1.051 && halfway == 0 { halfway = i * 40 }
    }
    let positions = (0..<100).map { i in feed(1.10 + 0.005 * sin(Double(i) * 0.8)) }
    print(
      "Step to half response (ms)", halfway, "steady test peak-to-peak (%)",
      100 * (positions.max()! - positions.min()!))
  }
}
