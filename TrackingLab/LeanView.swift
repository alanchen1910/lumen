import SwiftUI

struct TestOutput: View {
  @ObservedObject var lab: Lab
  var body: some View {
    if lab.changing {
      Color.black.ignoresSafeArea()
    } else if lab.showingSBS {
      HStack(spacing: 0) {
        LeanView(lab: lab, eye: 1).frame(maxWidth: .infinity).clipped()
        LeanView(lab: lab, eye: -1).frame(maxWidth: .infinity).clipped()
      }
    } else {
      LeanView(lab: lab)
    }
  }
}

struct LeanView: View {
  @ObservedObject var lab: Lab
  var eye: CGFloat = 0
  private var card: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Image(systemName: "eyeglasses").font(.system(size: 38))
        Text("Lumen").font(.system(size: 32, weight: .semibold))
        Spacer()
        if switching {
          Text(lab.modeLabel).font(.system(size: 40, weight: .bold)).foregroundStyle(.mint)
        } else if comparison {
          Text(lab.depthOn ? "B   Stereo + zoom" : "A   Zoom only")
            .font(.system(size: 40, weight: .bold)).foregroundStyle(.mint)
        } else {
          Text("Reading test").font(.system(size: 28)).foregroundStyle(.secondary)
        }
      }.padding(.horizontal, 48).frame(height: 92)
      Divider()
      VStack(alignment: .leading, spacing: 26) {
        Text("Across the bay").font(.system(size: 78, weight: .medium, design: .serif))
        Text("At dawn, a ferry leaves the harbor. Its wake draws two pale lines across the water.")
          .font(.system(size: 45, design: .serif)).lineSpacing(6)
        Text("High above the pier, a gull turns into the wind.").font(
          .system(size: 34, design: .serif))
        Text("On the far shore, the windows catch the first light.").font(
          .system(size: 25, design: .serif))
        Spacer()
        HStack(alignment: .bottom, spacing: 22) {
          ForEach([42, 34, 28, 24, 20, 16], id: \.self) { n in
            Text("Aa \(n)").font(.system(size: CGFloat(n), weight: .medium, design: .monospaced))
          }
        }.foregroundStyle(Color.mint)
      }.padding(54)
    }.frame(width: 1250, height: 660, alignment: .topLeading)
      .background(
        Color(red: 0.055, green: 0.096, blue: 0.15), in: RoundedRectangle(cornerRadius: 30)
      )
      .overlay(RoundedRectangle(cornerRadius: 30).stroke(.mint.opacity(0.8), lineWidth: 3))
      .foregroundStyle(.white)
  }
  var body: some View {
    GeometryReader { geometry in
      let unit = min(geometry.size.width / 1800, geometry.size.height / 1200)
      ZStack {
        Color.black
        if eye != 0 || switching {
          RoundedRectangle(cornerRadius: 40)
            .stroke(Color.blue.opacity(0.75), lineWidth: 3 * unit)
            .frame(width: (gainTest ? 1850 : 1620) * unit, height: (gainTest ? 970 : 885) * unit)
        }
        card.scaleEffect(unit * lab.lean.scale)
          .offset(x: eye * unit * lab.lean.disparity(enabled: lab.depthOn))
        VStack(spacing: 0) {
          HStack(spacing: 14) {
            if gainTest {
              Text("\(lab.gain)× sensitivity").font(.system(size: 40 * unit, weight: .bold))
                .foregroundStyle(.mint)
            }
            if comparison {
              Text(lab.depthOn ? "B" : "A").font(.system(size: 54 * unit, weight: .bold)).frame(
                width: 70 * unit)
            }
            Circle().fill(lab.lean.locked ? Color.mint : .orange).frame(width: 18, height: 18)
            Text(
              lab.lean.locked
                ? "Tracking"
                : markerless
                  ? lab.status
                  : lab.current?.zeroed == true ? "View held · face the tags" : lab.status)
            Text(String(format: "%.0f%%", 100 * lab.lean.scale)).monospacedDigit().bold()
          }.font(.system(size: 29 * unit, weight: .medium))
          Spacer()
          Text(
            switching
              ? "S   SBS / Ultrawide       D   Depth in SBS       1–3   Gain       ⌘R   Zero       Esc   End"
              : gainTest
                ? "1    2×       2    4×       3    6×         Space   Cycle      ⌘R   Zero      Esc   End"
                : comparison
                  ? "Manual"
                    + "     Space   Switch A/B     ⌘R   Zero     Esc   End"
                  : "⌘R   Zero position       ·       Esc   End demo"
          ).font(.system(size: 26 * unit))
            .foregroundStyle(.secondary)
        }.frame(height: 1050 * unit)
      }.frame(width: geometry.size.width, height: geometry.size.height)
    }.preferredColorScheme(.dark)
  }
}

struct RoomView: View {
  @ObservedObject var lab: Lab
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label(
        gainTest
          ? "\(lab.gain)× sensitivity"
          : comparison ? (lab.depthOn ? "B · Stereo + zoom" : "A · Zoom only") : "Markerless lean",
        systemImage: "viewfinder"
      ).font(.title2.bold())
      if switching {
        HStack {
          Button(lab.showingSBS ? "S · Use Ultrawide" : "S · Use SBS") { lab.switchMode?() }
            .disabled(lab.changing)
          Button(lab.depthOn ? "D · Depth off" : "D · Depth on") { lab.toggleDepth() }.disabled(
            lab.changing || !lab.showingSBS)
        }
      }
      Text(lab.status).foregroundStyle(lab.lean.locked ? Color.mint : .primary)
      HStack {
        Text("\(lab.current?.features ?? 0) features")
        Spacer()
        Text(String(format: "%.1f fps", lab.fps))
        Spacer()
        Text(String(format: "%.0f%%", lab.lean.scale * 100))
      }.monospacedDigit()
      Text(
        switching
          ? lab.modeLabel + " · Space cycles sensitivity"
          : gainTest
            ? "Press 1, 2 or 3 for 2×, 4× or 6× sensitivity. Space cycles through them. Compare with a small lean."
            : comparison
              ? "Space switches A/B. The view stays selected until you press Space again."
              : "Face a textured area. Set the reference while seated, then lean toward it. Camera processing stays on this Mac."
      ).font(.callout).foregroundStyle(.secondary)
      HStack {
        Button("Set reference") { lab.reset() }.keyboardShortcut("r", modifiers: .command)
        Spacer()
        Button("Stop camera") { NSApp.terminate(nil) }.keyboardShortcut(.escape, modifiers: [])
      }
    }.padding(22).frame(width: 410, height: 290).preferredColorScheme(.dark)
  }
}
