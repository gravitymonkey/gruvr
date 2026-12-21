import AppKit
import SwiftUI

/// The size and outline of the hardware body. The window is exactly this size and can't be
/// resized; everything outside the outline is transparent.
enum Enclosure {
    /// The rectangular top panel that holds the controls.
    static let panel = CGSize(width: 1400, height: 840)
    /// How far the curved bottom bulges below the panel.
    static let chin: CGFloat = 64
    static let size = CGSize(width: panel.width, height: panel.height + chin)
}

/// The body outline: square-ish top corners, straight sides, then a bottom edge that sweeps
/// round from each side into a shallow belly in the middle.
struct EnclosureShape: Shape {
    var topRadius: CGFloat = 14
    var chin: CGFloat = Enclosure.chin

    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        let sideBottom = h - chin - 24          // where the sides stop being straight
        let shoulder = h - chin * 0.35          // depth reached at the outer bottom corners
        var p = Path()
        p.move(to: CGPoint(x: topRadius, y: 0))
        p.addLine(to: CGPoint(x: w - topRadius, y: 0))
        p.addArc(tangent1End: CGPoint(x: w, y: 0), tangent2End: CGPoint(x: w, y: topRadius), radius: topRadius)
        p.addLine(to: CGPoint(x: w, y: sideBottom))
        // Right corner rounds under, then the edge eases down into the belly.
        p.addCurve(to: CGPoint(x: w - 90, y: shoulder),
                   control1: CGPoint(x: w, y: shoulder - 8),
                   control2: CGPoint(x: w - 30, y: shoulder))
        p.addCurve(to: CGPoint(x: w / 2, y: h),
                   control1: CGPoint(x: w * 0.72, y: shoulder),
                   control2: CGPoint(x: w * 0.64, y: h))
        p.addCurve(to: CGPoint(x: 90, y: shoulder),
                   control1: CGPoint(x: w * 0.36, y: h),
                   control2: CGPoint(x: w * 0.28, y: shoulder))
        p.addCurve(to: CGPoint(x: 0, y: sideBottom),
                   control1: CGPoint(x: 30, y: shoulder),
                   control2: CGPoint(x: 0, y: shoulder - 8))
        p.addLine(to: CGPoint(x: 0, y: topRadius))
        p.addArc(tangent1End: CGPoint(x: 0, y: 0), tangent2End: CGPoint(x: topRadius, y: 0), radius: topRadius)
        p.closeSubpath()
        return p
    }
}

/// The curved lower part of the body: a speaker grille either side of the boombox logo.
struct Chin: View {
    var body: some View {
        HStack(spacing: 28) {
            Grille().frame(width: 260, height: 26)
            Nameplate()
            Grille().frame(width: 260, height: 26)
        }
    }
}

/// The boombox logo on a cream plate, like the app icon, so its dark body reads on the
/// chassis. Clicking it opens the project's GitHub page.
struct Nameplate: View {
    static let projectURL = URL(string: "https://github.com/gravitymonkey/gruvr")!
    @State private var hovering = false

    var body: some View {
        Link(destination: Self.projectURL) {
            Logo()
                .frame(height: 36)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(LinearGradient(colors: [Color(red: 0.98, green: 0.97, blue: 0.93),
                                                      Color(red: 0.91, green: 0.88, blue: 0.82)],
                                             startPoint: .top, endPoint: .bottom))
                        .shadow(color: .black.opacity(hovering ? 0.8 : 0.6), radius: hovering ? 4 : 2, y: 1)
                )
                .scaleEffect(hovering ? 1.04 : 1)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("grüvr on GitHub")
        .accessibilityLabel("grüvr on GitHub")
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
}

/// The grüvr boombox, drawn from the SVG in the package resources.
struct Logo: View {
    static let image: NSImage? = Bundle.module.url(forResource: "logo", withExtension: "svg")
        .flatMap(NSImage.init(contentsOf:))

    var body: some View {
        if let image = Self.image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .accessibilityLabel("grüvr")
        }
    }
}

/// Rows of punched holes.
private struct Grille: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 7
            var row = 0
            var y: CGFloat = 3
            while y < size.height {
                var x: CGFloat = row.isMultiple(of: 2) ? 3 : 3 + step / 2
                while x < size.width - 2 {
                    ctx.fill(Path(ellipseIn: CGRect(x: x - 1.6, y: y - 1.6, width: 3.2, height: 3.2)),
                             with: .color(.black.opacity(0.7)))
                    x += step
                }
                y += step * 0.87
                row += 1
            }
        }
    }
}

/// Turns the hosting window into a fixed-size, see-through frame so only the enclosure
/// shape shows: no title bar, no resizing, no full screen, and a shadow that follows the
/// shape. The close and minimise buttons stay.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ConfiguringView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ConfiguringView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.styleMask.remove(.resizable)
            window.collectionBehavior.insert(.fullScreenNone)
            window.standardWindowButton(.zoomButton)?.isHidden = true
            window.isMovableByWindowBackground = true
            window.setContentSize(Enclosure.size)
            DispatchQueue.main.async {
                window.invalidateShadow()
                // AppKit puts the cursor in the first text field (Tempo). Start with none, so
                // ⌘Z, space and B/H/D act on the panel rather than on a field.
                window.makeFirstResponder(nil)
            }
        }
    }
}
