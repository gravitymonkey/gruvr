/// The ranges grüvr accepts. The controller refuses values outside them and the command
/// schemas publish them, so both read them from here.
public enum Limits {
    /// Section lengths in bars.
    public static let bars = [4, 8, 12, 16, 20, 24, 28, 32]
    public static let tempo = 40.0...240.0
    public static let swing = 0.0...0.5
    public static let variation = 0.0...1.0
}

public enum NumberText {
    /// "92", or "92.5" when it isn't whole.
    public static func plain(_ x: Double) -> String {
        x == x.rounded() && abs(x) < 1e15 ? String(Int(x)) : String(format: "%g", x)
    }

    /// 0.25 as "25%".
    public static func percent(_ x: Double) -> String { plain((x * 100).rounded()) + "%" }
}
