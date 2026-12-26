import Foundation

@main struct Tests {
  static func main() {
    let wide = Output(name: "VITURE Beast", width: 3840, height: 1200, hz: 60)
    let single = Output(name: "VITURE Beast", width: 1920, height: 1200, hz: 60)
    let dummy = Output(name: "Dummy 16:9", width: 3840, height: 1200, hz: 60)
    let wrongRate = Output(name: "VITURE Beast", width: 3840, height: 1200, hz: 120)
    var check = Check(target: .wide, deadline: 15)
    precondition(check.observe([dummy], now: 0) == .waiting)
    precondition(check.observe([wide], now: 1) == .waiting)
    precondition(check.observe([], now: 1.5) == .waiting)
    precondition(check.observe([dummy, wide], now: 2.5) == .waiting)
    precondition(check.observe([wide, wide], now: 4) == .waiting)
    precondition(check.observe([wrongRate], now: 5) == .waiting)
    precondition(check.observe([single], now: 6) == .waiting)
    precondition(check.observe([wide], now: 7) == .waiting)
    precondition(check.observe([wide, dummy], now: 8) == .matched)
    var missing = Check(target: .single, deadline: 15)
    precondition(missing.observe([], now: 15) == .expired)
    var normal = Check(target: .single, deadline: 15)
    precondition(normal.observe([single], now: 1) == .waiting)
    precondition(normal.observe([single], now: 2) == .matched)
    print("12 checks passed")
  }
}
