import GruvrCommands
import SwiftUI

/// The drum-machine look: a dark chassis, amber backlit LCDs, chunky keys with LEDs and
/// rotary knobs. Purely visual: every control keeps its behaviour.
enum HW {
    static let chassisTop = Color(red: 0.19, green: 0.19, blue: 0.21)
    static let chassisBottom = Color(red: 0.12, green: 0.12, blue: 0.13)
    static let recess = Color(red: 0.07, green: 0.07, blue: 0.08)
    static let silk = Color(red: 0.78, green: 0.76, blue: 0.70)
    static let lcdBack = Color(red: 0.05, green: 0.05, blue: 0.03)
    static let lcd = Color(red: 1.0, green: 0.64, blue: 0.16)
    static let cream = Color(red: 0.88, green: 0.86, blue: 0.80)
    static let red = Color(red: 0.93, green: 0.27, blue: 0.16)
    static let ledRed = Color(red: 1.0, green: 0.22, blue: 0.16)
    static let ledGreen = Color(red: 0.35, green: 1.0, blue: 0.35)
    static let ledAmber = Color(red: 1.0, green: 0.72, blue: 0.1)

    static func partColor(_ p: Part) -> Color {
        switch p {
        case .bass: Color(red: 0.35, green: 0.75, blue: 1.0)
        case .horns: Color(red: 1.0, green: 0.62, blue: 0.2)
        case .drums: Color(red: 0.45, green: 0.95, blue: 0.45)
        }
    }

    static func lcdFont(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold, design: .monospaced) }
}

// MARK: - Chassis

/// The brushed metal body the panels sit on.
struct Chassis: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [HW.chassisTop, HW.chassisBottom], startPoint: .top, endPoint: .bottom)
            // Fine horizontal brushing.
            Canvas { ctx, size in
                var y: CGFloat = 0
                while y < size.height {
                    ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)),
                             with: .color(.white.opacity(y.truncatingRemainder(dividingBy: 6) < 3 ? 0.018 : 0.0)))
                    y += 1.5
                }
            }
        }
        .ignoresSafeArea()
    }
}

/// A recessed section of the panel with a silkscreened title.
struct PanelSection<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Silk(title) }
            content
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.black.opacity(0.22))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.06), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 1, y: -1)
        )
    }
}

/// A screw head, for the corners of the panel.
struct Screw: View {
    var body: some View {
        Circle()
            .fill(RadialGradient(colors: [Color(white: 0.55), Color(white: 0.25)], center: .topLeading, startRadius: 0, endRadius: 9))
            .overlay(Rectangle().fill(Color.black.opacity(0.55)).frame(width: 7, height: 1.5).rotationEffect(.degrees(35)))
            .frame(width: 9, height: 9)
            .shadow(color: .black.opacity(0.6), radius: 1, y: 1)
    }
}

/// Small printed panel lettering.
struct Silk: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold).width(.expanded))
            .tracking(1.2)
            .foregroundStyle(HW.silk.opacity(0.75))
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - LCD

/// A backlit display window.
struct LCD<Content: View>: View {
    var padding: CGFloat = 6
    @ViewBuilder var content: Content

    var body: some View {
        content
            .foregroundStyle(HW.lcd)
            .shadow(color: HW.lcd.opacity(0.55), radius: 3)
            .padding(.horizontal, padding)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(LinearGradient(colors: [HW.lcdBack, Color(red: 0.09, green: 0.08, blue: 0.04)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black, lineWidth: 1.5))
                    .overlay(RoundedRectangle(cornerRadius: 4).inset(by: 1.5).stroke(Color.white.opacity(0.04), lineWidth: 1))
            )
    }
}

/// An editable LCD readout: a plain text field in amber.
struct LCDField: View {
    @Binding var text: String
    var prompt: String = ""
    var size: CGFloat = 14
    var alignment: TextAlignment = .center
    /// Called on Return and when focus leaves, so a change lands once, not per letter.
    var onCommit: (() -> Void)? = nil
    @FocusState private var focused: Bool

    var body: some View {
        LCD {
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(HW.lcd.opacity(0.3)))
                .textFieldStyle(.plain)
                .font(HW.lcdFont(size))
                .multilineTextAlignment(alignment)
                .focused($focused)
                .onSubmit { onCommit?(); focused = false }
                .onChange(of: focused) { if !focused { onCommit?() } }
        }
    }
}

/// A menu whose face is an LCD showing the current choice.
struct LCDMenu<Value: Hashable, Items: View>: View {
    @Binding var selection: Value
    let label: String
    var width: CGFloat? = nil
    @ViewBuilder var items: Items

    var body: some View {
        Menu {
            Picker("", selection: $selection) { items }
                .pickerStyle(.inline)
                .labelsHidden()
        } label: {
            LCD {
                HStack(spacing: 4) {
                    Text(label).font(HW.lcdFont(13)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.7)
                }
                .frame(width: width)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

// MARK: - Keys and LEDs

/// A light that glows when on.
struct LED: View {
    var on: Bool
    var color: Color = HW.ledRed
    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(on ? color : Color(white: 0.15))
            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 0.5))
            .overlay(Circle().fill(.white.opacity(on ? 0.5 : 0.08)).frame(width: size * 0.35).offset(x: -size * 0.15, y: -size * 0.15))
            .shadow(color: on ? color.opacity(0.9) : .clear, radius: on ? 4 : 0)
            .frame(width: size, height: size)
    }
}

/// A chunky key. `face` is its cap colour; dark keys get light lettering.
struct KeyStyle: ButtonStyle {
    var face: Color = Color(white: 0.27)
    var minWidth: CGFloat = 30
    var height: CGFloat = 26

    func makeBody(configuration: Configuration) -> some View {
        KeyBody(face: face, minWidth: minWidth, height: height, pressed: configuration.isPressed) {
            configuration.label
        }
    }
}

struct KeyBody<Label: View>: View {
    let face: Color
    let minWidth: CGFloat
    let height: CGFloat
    let pressed: Bool
    @ViewBuilder var label: Label
    @Environment(\.isEnabled) private var enabled

    private var isLight: Bool { face == HW.cream }

    var body: some View {
        label
            .font(.system(size: 10, weight: .heavy).width(.expanded))
            .foregroundStyle(isLight ? Color(white: 0.15) : HW.silk)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(minWidth: minWidth, minHeight: height)
            .background(
                ZStack {
                    // The key's side, seen below the cap.
                    RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.7)).offset(y: pressed ? 0.5 : 2.5)
                    RoundedRectangle(cornerRadius: 5)
                        .fill(LinearGradient(colors: [face.opacity(1), face.opacity(0.8)], startPoint: .top, endPoint: .bottom))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.18), lineWidth: 0.75).padding(0.5))
                        .brightness(pressed ? -0.08 : 0)
                }
            )
            .offset(y: pressed ? 2 : 0)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// A key with an LED above its lettering, lit while on.
struct LEDKeyStyle: ToggleStyle {
    var color: Color = HW.ledRed
    var face: Color = Color(white: 0.27)
    var minWidth: CGFloat = 38

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            VStack(spacing: 3) {
                LED(on: configuration.isOn, color: color, size: 5)
                configuration.label
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(KeyStyle(face: face, minWidth: minWidth, height: 34))
    }
}

// MARK: - Knob

/// A rotary knob over `range`. Drag up or down to turn it; double-click resets it.
/// `onCommit` runs when a turn ends, for settings that are expensive to apply.
struct Knob: View {
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var defaultValue: Double
    var size: CGFloat = 40
    var onCommit: () -> Void = {}

    @State private var start: Double?

    private static let sweep = 270.0

    private var fraction: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }

    var body: some View {
        ZStack {
            // Scale ticks printed around the knob.
            ForEach(0..<11, id: \.self) { i in
                Rectangle()
                    .fill(HW.silk.opacity(i == 0 || i == 10 ? 0.7 : 0.35))
                    .frame(width: 1, height: i % 5 == 0 ? 5 : 3)
                    .offset(y: -size / 2 - 5)
                    .rotationEffect(.degrees(-Self.sweep / 2 + Self.sweep * Double(i) / 10))
            }
            // Lit arc showing the value.
            Circle()
                .trim(from: 0, to: fraction * Self.sweep / 360)
                .stroke(HW.lcd, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(90 + (360 - Self.sweep) / 2))
                .frame(width: size + 4, height: size + 4)
                .shadow(color: HW.lcd.opacity(0.7), radius: 3)
            // The knob itself.
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.36), Color(white: 0.13)], center: .init(x: 0.35, y: 0.3),
                                     startRadius: 1, endRadius: size * 0.7))
                .overlay(Circle().stroke(Color.black, lineWidth: 1))
                .overlay(Circle().inset(by: size * 0.14).stroke(Color.white.opacity(0.08), lineWidth: 1))
                .overlay(
                    Capsule().fill(Color.white.opacity(0.9))
                        .frame(width: 2.5, height: size * 0.28)
                        .offset(y: -size * 0.3)
                        .rotationEffect(.degrees(-Self.sweep / 2 + Self.sweep * fraction))
                )
                .shadow(color: .black.opacity(0.7), radius: 3, y: 2)
                .frame(width: size, height: size)
        }
        .frame(width: size + 16, height: size + 16)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if start == nil { start = value }
                    let span = range.upperBound - range.lowerBound
                    let v = start! + Double(-g.translation.height + g.translation.width * 0.5) / 160 * span
                    value = min(max(v, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in
                    start = nil
                    onCommit()
                }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            value = defaultValue
            onCommit()
        })
        .accessibilityElement()
        .accessibilityValue(Text("\(Int((fraction * 100).rounded())) percent"))
        .accessibilityAdjustableAction { dir in
            let step = (range.upperBound - range.lowerBound) / 20
            value = min(max(value + (dir == .increment ? step : -step), range.lowerBound), range.upperBound)
            onCommit()
        }
    }
}
