import AppKit

// Keep the physical output covered across capture startup and teardown.
@MainActor final class Shield: NSObject, NSApplicationDelegate {
  var window: NSWindow?
  func applicationDidFinishLaunching(_ notification: Notification) {
    refresh()
    DispatchQueue.main.asyncAfter(deadline: .now() + 175) { NSApp.terminate(nil) }
  }
  func applicationDidChangeScreenParameters(_ notification: Notification) { refresh() }
  func refresh() {
    guard
      let output = NSScreen.screens.first(where: {
        $0.localizedName.localizedCaseInsensitiveContains("VITURE Beast")
          && CGDisplayIsBuiltin(
            $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 ?? 0) == 0
      })
    else {
      window?.orderOut(nil)
      return
    }
    let panel =
      window
      ?? NSWindow(
        contentRect: output.frame, styleMask: .borderless, backing: .buffered, defer: false)
    panel.backgroundColor = .black
    panel.isOpaque = true
    panel.ignoresMouseEvents = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
    panel.setFrame(output.frame, display: true)
    panel.orderFrontRegardless()
    window = panel
    print("covered", output.frame.width, output.frame.height)
    fflush(stdout)
  }
}
@main @MainActor struct Main {
  static func main() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let shield = Shield()
    app.delegate = shield
    withExtendedLifetime(shield) { app.run() }
  }
}
