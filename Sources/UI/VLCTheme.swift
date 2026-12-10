import SwiftUI

enum VLCTheme {
    /// VLC 的橙色，偏琥珀，不要在深色底上太刺眼。
    static let orange = Color(red: 1.0, green: 0.53, blue: 0.02)
    static let orangeSoft = Color(red: 1.0, green: 0.68, blue: 0.28)
    static let bg = Color(red: 0.045, green: 0.045, blue: 0.055)
    static let bgRaised = Color(red: 0.075, green: 0.075, blue: 0.09)
    static let card = Color.white.opacity(0.055)
    static let cardStrong = Color.white.opacity(0.09)
    static let textDim = Color.white.opacity(0.56)
    static let textFaint = Color.white.opacity(0.34)
    static let hairline = Color.white.opacity(0.10)

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    static func signedClock(_ seconds: Double) -> String {
        let sign = seconds >= 0 ? "+" : "−"
        return sign + clock(abs(seconds))
    }
}
