import AppKit

@main struct PreferenceTests {
  @MainActor static func main() async {
    // Run in a process with a unique executable name to isolate preferences.
    precondition(Bundle.main.bundleIdentifier != "app.lumenxr.Lumen")
    var connection = ConnectionTrigger()
    func shouldStart(
      _ connected: Bool, enabled: Bool = true, busy: Bool = false, active: Bool = false
    ) -> Bool {
      connection.observe(connected: connected, enabled: enabled, busy: busy, active: active)
    }
    precondition(!shouldStart(false))
    precondition(shouldStart(true))
    precondition(!shouldStart(true, active: true))
    precondition(!shouldStart(true))
    precondition(!shouldStart(false))
    precondition(!shouldStart(true, busy: true))
    precondition(shouldStart(true))
    precondition(!shouldStart(false))
    precondition(!shouldStart(true, enabled: false))
    precondition(!shouldStart(true))
    precondition(!shouldStart(false))
    precondition(shouldStart(true))
    print("Login wait, attach, display churn, manual stop, retry and reconnect passed")
    let initial = Stack()
    precondition(initial.isolate)
    await initial.setIsolation(false)
    precondition(!Stack().isolate)
    await initial.setIsolation(true)
    precondition(Stack().isolate)
    precondition(initial.autoStart && initial.useWide && initial.movement == .slide)
    precondition(initial.chinScroll && !initial.reversePitch)
    precondition(initial.tilt == 10 && initial.upperTilt == 10)
    precondition(initial.horizontal == 0 && initial.vertical == 0)
    initial.horizontal = 60
    initial.vertical = 60
    precondition(Stack().horizontal == 60 && Stack().vertical == 60)
    initial.horizontal = 0
    initial.vertical = 0
    let reset = Stack()
    precondition(reset.horizontal == 0 && reset.vertical == 0)
    print("Neutral Slide defaults, 10° gestures, +60 px preset and zero overrides passed")
    initial.autoStart = false
    initial.native = false
    initial.hybrid = false
    initial.fullHeight = false
    initial.reversePitch = true
    initial.reverseYaw = true
    initial.chinScroll = false
    initial.zoom = 122
    initial.width = 72
    initial.gap = 3
    initial.movement = .scroll
    initial.vertical = -23
    initial.horizontal = 46
    initial.upperTilt = 11
    initial.tilt = 8
    let saved = Stack()
    precondition(!saved.autoStart && !saved.native && !saved.hybrid && !saved.fullHeight)
    precondition(saved.reversePitch && saved.reverseYaw && !saved.chinScroll)
    precondition(saved.zoom == 122 && saved.width == 72 && saved.gap == 3)
    precondition(saved.movement == .scroll && saved.vertical == -23 && saved.horizontal == 46)
    precondition(saved.upperTilt == 11 && saved.tilt == 8)
    let device = Session()
    device.target = .single
    device.size = 4
    device.distance = 8
    let restored = Session()
    precondition(restored.target == .single && restored.size == 4 && restored.distance == 8)
    print("Launch defaults and restored desktop, gesture, alignment and device settings passed")
  }
}
