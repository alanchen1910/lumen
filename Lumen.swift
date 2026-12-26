import AppKit
import Combine
import SwiftUI

struct Output: Equatable {
  let name: String
  let width, height, hz: Int
  var isBeast: Bool { name.localizedCaseInsensitiveContains("VITURE Beast") }
  var summary: String { "\(width) × \(height)" + (hz > 0 ? " · \(hz) Hz" : "") }
  static func current() -> [Output] {
    NSScreen.screens.compactMap { screen in
      guard
        let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
          as? CGDirectDisplayID,
        let mode = CGDisplayCopyDisplayMode(id)
      else { return nil }
      return Output(
        name: screen.localizedName, width: mode.pixelWidth, height: mode.pixelHeight,
        hz: Int(mode.refreshRate.rounded()))
    }
  }
}

enum Target: String, CaseIterable {
  case single, wide
  var title: String { self == .single ? "Single" : "Ultrawide" }
  var width: Int { self == .single ? 1920 : 3840 }
  var code: Int { self == .single ? 0x34 : 0x40 }
}

struct Check {
  enum Result { case waiting, matched, expired }
  let target: Target
  let deadline: TimeInterval
  var since: TimeInterval?
  mutating func observe(_ outputs: [Output], now: TimeInterval) -> Result {
    if now >= deadline { return .expired }
    let devices = outputs.filter(\.isBeast)
    guard devices.count == 1, let device = devices.first, device.width == target.width,
      device.height == 1200, device.hz == 60
    else {
      since = nil
      return .waiting
    }
    if let since, now - since >= 1 { return .matched }
    if since == nil { since = now }
    return .waiting
  }
}

@MainActor final class Session: ObservableObject {
  @Published var outputs = Output.current()
  @Published var target =
    Target(rawValue: UserDefaults.standard.string(forKey: "displayTarget") ?? "") ?? .wide
  {
    didSet { UserDefaults.standard.set(target.rawValue, forKey: "displayTarget") }
  }
  @Published var message = ""
  @Published var busy = false
  @Published var confirm = false
  @Published var owner = ""
  @Published var history = [String]()
  @Published var size = UserDefaults.standard.object(forKey: "device.size") as? Int ?? 2 {
    didSet { UserDefaults.standard.set(size, forKey: "device.size") }
  }
  @Published var distance = UserDefaults.standard.object(forKey: "device.distance") as? Int ?? 4 {
    didSet { UserDefaults.standard.set(distance, forKey: "device.distance") }
  }
  private var operation: Task<Void, Never>?
  private let bridge = Bundle.main.executableURL!.deletingLastPathComponent()
    .appendingPathComponent("BeastBridge")
  var connected: Bool { outputs.filter(\.isBeast).count == 1 }
  var sdk: Bool { FileManager.default.isExecutableFile(atPath: bridge.path) }
  var canSend: Bool { sdk && connected && owner.isEmpty && !busy }
  func record(_ text: String) {
    let time = Date.now.formatted(date: .omitted, time: .standard)
    history = Array((["\(time)  \(text)"] + history).prefix(40))
  }
  func refresh() {
    let current = Output.current()
    if current != outputs || history.isEmpty {
      if !busy { message = "" }
      outputs = current
      record(current.filter(\.isBeast).map(\.summary).first ?? "Beast disconnected")
    }
    let active =
      NSWorkspace.shared.runningApplications.first {
        $0.bundleIdentifier == "com.viture.spacewalker"
          || ["SpaceWalker", "Immersive3D", "Immersive 3D", "VITURE Immersive 3D"].contains(
            $0.localizedName ?? "")
      }?.localizedName ?? ""
    if active != owner { owner = active }
  }
  private func send(_ command: String) async throws -> String {
    refresh()
    guard connected, owner.isEmpty || command == "read" else {
      throw Failure("Check the connection and quit competing display apps.")
    }
    let process = Process()
    let output = Pipe()
    process.executableURL = bridge
    process.arguments = [command]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    try Task.checkCancellation()
    try process.run()
    let end = ProcessInfo.processInfo.systemUptime + 6
    while process.isRunning {
      if Task.isCancelled || ProcessInfo.processInfo.systemUptime >= end {
        process.terminate()
        try Task.checkCancellation()
        throw Failure("USB helper stopped responding. Reconnect the Beast before retrying.")
      }
      try? await Task.sleep(for: .milliseconds(100))
    }
    try Task.checkCancellation()
    let response = String(
      decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self
    )
    .trimmingCharacters(in: .whitespacesAndNewlines)
    guard process.terminationStatus == 0 else {
      if !response.isEmpty { throw Failure(response) }
      throw Failure("USB command failed. Check native mode and reconnect the glasses.")
    }
    return response
  }
  struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ reason: String) { errorDescription = reason }
  }
  func run(_ command: String, title: String, check: Target? = nil) {
    guard !busy else { return }
    busy = true
    message = title
    record(title)
    operation = Task {
      defer {
        busy = false
        operation = nil
        record(message)
      }
      do {
        let manual = command == "observe"
        if !manual {
          let result = try await send(command)
          if command == "read" {
            let names = [
              51: "Single 1080p · 120 Hz", 54: "Single 1200p · 120 Hz", 49: "Single 1080p",
              52: "Single 1200p", 55: "SBS 1080p", 58: "SBS 1200p", 61: "Ultrawide 1080p",
              64: "Ultrawide 1200p",
            ]
            guard let value = Int(result), value >= 0 else {
              throw Failure("The Beast did not return a display mode.")
            }
            message = "Device mode · " + (names[value] ?? "code \(value)")
            return
          }
        }
        guard let check else {
          message = "Device accepted the command."
          return
        }
        var test = Check(
          target: check, deadline: ProcessInfo.processInfo.systemUptime + (manual ? 60 : 15))
        while true {
          try Task.checkCancellation()
          refresh()
          switch test.observe(outputs, now: ProcessInfo.processInfo.systemUptime) {
          case .waiting: try await Task.sleep(for: .milliseconds(250))
          case .expired:
            throw Failure(
              "Target resolution unconfirmed. Hold L+ and select Default with L1. Reconnect USB-C if needed."
            )
          case .matched:
            if manual {
              message =
                "macOS confirms \(check.width) × 1200 at 60 Hz. Check the mode in the glasses."
            } else {
              let actual = try await send("read")
              guard Int(actual) == check.code else {
                throw Failure("Resolution matched. Device mode could not be confirmed.")
              }
              message = "\(check.title) verified by macOS and the Beast."
            }
            return
          }
        }
      } catch is CancellationError { message = "Monitoring stopped." } catch {
        message = error.localizedDescription
      }
    }
  }
  func cancel() { operation?.cancel() }
}

struct Dashboard: View {
  @ObservedObject var session: Session
  let changes = NotificationCenter.default.publisher(
    for: NSApplication.didChangeScreenParametersNotification
  )
  .debounce(for: .milliseconds(350), scheduler: RunLoop.main)
  let timer = Timer.publish(every: 3, on: .main, in: .common).autoconnect()
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      HStack {
        Image(systemName: "eyeglasses").font(.largeTitle).foregroundStyle(.mint)
        VStack(alignment: .leading) {
          Text("VITURE Beast").font(.title2.bold())
          Text(session.outputs.first(where: \.isBeast)?.summary ?? "Waiting for USB-C")
            .monospacedDigit()
        }
        Spacer()
        Label(
          session.sdk ? "SDK installed" : "Manual controls",
          systemImage: session.sdk ? "cable.connector" : "hand.tap"
        )
        .foregroundStyle(.secondary)
      }
      Divider()
      Text("Target layout").font(.headline)
      HStack(spacing: 12) {
        ForEach(Target.allCases, id: \.self) { target in
          Button {
            session.target = target
            session.message = ""
          } label: {
            VStack(spacing: 9) {
              RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 2)
                .frame(width: target == .wide ? 112 : 56, height: 35)
                .foregroundStyle(session.target == target ? Color.mint : .secondary)
              Text(target.title).font(.headline)
              Text("\(target.width) × 1200 · 60 Hz").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity).padding(14)
              .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
              .overlay(
                RoundedRectangle(cornerRadius: 12).stroke(
                  session.target == target ? Color.mint : .clear, lineWidth: 2))
          }.buttonStyle(.plain).disabled(session.busy)
        }
      }
      if !session.owner.isEmpty {
        Label("Quit \(session.owner) before switching modes.", systemImage: "pause.circle")
          .foregroundStyle(.orange)
      }
      if !session.sdk {
        Text(
          "Hold L+ and choose \(session.target == .wide ? "UltraWide" : "Default") with L1. Hold L1 to open Display and choose 1200p at 60 Hz."
        ).fixedSize(horizontal: false, vertical: true)
        Link(
          "Get the XR Glasses SDK ↗",
          destination: URL(string: "https://www.viture.com/en-US/developer")!)
      }
      HStack {
        if session.sdk {
          Button("Switch display…") { session.confirm = true }.buttonStyle(.borderedProminent)
            .disabled(!session.canSend)
          Button("Read device mode") { session.run("read", title: "Reading mode") }.disabled(
            !session.connected || session.busy)
        }
        Button("Verify resolution") {
          session.run(
            "observe", title: "Watching for \(session.target.width) × 1200…", check: session.target)
        }.disabled(session.busy)
        if session.busy {
          ProgressView().controlSize(.small)
          Button("Stop") { session.cancel() }
        }
      }
      if !session.message.isEmpty {
        Text(session.message).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
      }
      Divider()
      Text("Position").font(.headline)
      if session.sdk {
        HStack {
          ForEach(["Anchor", "Follow", "Fixed", "Center"], id: \.self) { action in
            Button(action) { session.run(action.lowercased(), title: action) }
          }
        }.disabled(!session.canSend)
        HStack {
          Stepper("Size \(session.size+1)/5", value: $session.size, in: 0...4)
          Button("Set size") { session.run("size\(session.size)", title: "Setting size") }
          Spacer()
          Stepper("Distance \(session.distance+1)/10", value: $session.distance, in: 0...9)
          Button("Set distance") {
            session.run("dist\(session.distance)", title: "Setting distance")
          }
        }.disabled(!session.canSend)
      } else {
        Text(
          "Tap R1 for tracking modes. Hold R1 in Anchor to recenter. Hold R+ for size or R− for distance, then adjust with R+ / R−."
        ).fixedSize(horizontal: false, vertical: true)
      }
      DisclosureGroup("Display activity") {
        ScrollView {
          Text(session.history.joined(separator: "\n")).font(.system(.caption, design: .monospaced))
            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: 85)
      }
      HStack {
        Text("Recovery · Hold L+ → Default → L1").foregroundStyle(.secondary)
        Spacer()
        Button("Displays…") {
          NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")!)
        }
      }
    }.onAppear { session.refresh() }.onReceive(changes) { _ in
      session.refresh()
    }.onReceive(timer) { _ in session.refresh() }
      .alert("Switch to \(session.target.title)?", isPresented: $session.confirm) {
        Button("Switch") {
          session.run(
            session.target.rawValue, title: "Switching to \(session.target.title)",
            check: session.target)
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(
          "The display may briefly disconnect. Lumen sends one request and checks the result for 15 seconds. Hold L+ and choose Default to recover."
        )
      }
  }
}
