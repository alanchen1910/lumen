import AppKit
import ServiceManagement
import SwiftUI

// Consume each connection once. Creating or closing virtual monitors also
// generates display notifications and must never begin another session.
struct ConnectionTrigger {
  private var consumed = false

  mutating func observe(connected: Bool, enabled: Bool, busy: Bool, active: Bool) -> Bool {
    if !connected {
      consumed = false
      return false
    }
    guard !consumed else { return false }
    if active || !enabled {
      consumed = true
      return false
    }
    guard !busy else { return false }
    consumed = true
    return true
  }
}

// ScreenCaptureKit can stop streams before the workspace announces sleep.
// Retain the live session through this grace period and coalesce wake events.
struct WakePolicy {
  enum Action { case wait, restore, close }
  private(set) var sleeping = false
  private var interruptedAt: TimeInterval?
  private var wakeTime: TimeInterval?

  mutating func sleep() {
    sleeping = true
    wakeTime = nil
  }
  mutating func wake(at time: TimeInterval, live: Bool) {
    if live && (sleeping || interruptedAt != nil) { wakeTime = time }
    sleeping = false
  }
  mutating func interrupted(at time: TimeInterval) {
    if interruptedAt == nil { interruptedAt = time }
  }
  mutating func clear() {
    interruptedAt = nil
    wakeTime = nil
  }
  mutating func action(at time: TimeInterval, connected: Bool) -> Action {
    guard !sleeping else { return .wait }
    if let wakeTime {
      if time - wakeTime < 2 { return .wait }
      if !connected && time - wakeTime < 15 { return .wait }
      clear()
      return connected ? .restore : .close
    }
    if let interruptedAt, time - interruptedAt >= 3 {
      clear()
      return .close
    }
    return .wait
  }
  var pending: Bool { sleeping || wakeTime != nil || interruptedAt != nil }
}

@MainActor final class LoginItem: ObservableObject {
  @Published private(set) var status = SMAppService.mainApp.status
  @Published private(set) var failure: String?

  func refresh() {
    status = SMAppService.mainApp.status
    if status == .enabled { failure = nil }
  }

  func setEnabled(_ enabled: Bool) {
    refresh()
    failure = nil
    do {
      if enabled {
        if status == .requiresApproval {
          SMAppService.openSystemSettingsLoginItems()
        } else if status != .enabled {
          try SMAppService.mainApp.register()
        }
      } else if status != .notRegistered {
        try SMAppService.mainApp.unregister()
      }
    } catch { failure = error.localizedDescription }
    refresh()
  }
}

struct LumenMenu: View {
  let delegate: StackDelegate
  @ObservedObject var stack: Stack
  @ObservedObject var session: Session
  @ObservedObject var login: LoginItem
  @ObservedObject var lean: LeanController

  var body: some View {
    Text(
      stack.busy
        ? stack.status
        : stack.active
          ? (stack.live ? "Desktops active" : "Preview active")
          : session.connected ? "VITURE Beast connected" : "Waiting for VITURE Beast")
    if stack.canLean {
      Toggle("Lean to zoom", isOn: Binding(get: { lean.enabled }, set: stack.setLean))
      if lean.enabled { Button("Zero lean") { lean.zero() } }
    }
    Button("Show Lumen…") { delegate.showControls() }.keyboardShortcut(",")
    if stack.active {
      Button(stack.live ? "Stop desktops" : "Stop preview") { Task { await stack.stop() } }
        .disabled(stack.busy)
    } else {
      Button("Start desktops") {
        if !CGPreflightScreenCaptureAccess() { delegate.showControls() }
        Task { await stack.start(true) }
      }.disabled(stack.busy || session.busy || !session.connected)
    }
    Divider()
    Toggle(
      "Keep cursor off Beast",
      isOn: Binding(
        get: { stack.isolate },
        set: { enabled in
          Task { await stack.setIsolation(enabled) }
        })
    ).disabled(stack.busy || session.busy)
    Toggle("Start on connect", isOn: $stack.autoStart)
    Toggle(
      "Open at Login",
      isOn: Binding(get: { login.status == .enabled }, set: { login.setEnabled($0) }))
    if login.status == .requiresApproval || login.failure != nil {
      Button("Review Login Items…") { SMAppService.openSystemSettingsLoginItems() }
    }
    Button("User Guide") {
      if let guide = Bundle.main.url(forResource: "README", withExtension: "md") {
        NSWorkspace.shared.open(guide)
      }
    }
    Divider()
    Button("Quit Lumen") { NSApp.terminate(nil) }.keyboardShortcut("q").disabled(
      stack.busy || session.busy)
  }
}
