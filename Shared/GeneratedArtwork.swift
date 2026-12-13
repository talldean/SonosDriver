import SwiftUI

// Shared by the app and the widgets (2.47), so a Channel with no picture looks the same in both.

/// A gradient tile in a color that's always the same for a given name, with its initials.
struct GeneratedArtwork: View {
    let title: String

    var body: some View {
        let hue = Self.hue(for: title)
        GeometryReader { geo in
            LinearGradient(
                colors: [Color(hue: hue, saturation: 0.55, brightness: 0.75),
                         Color(hue: (hue + 0.08).truncatingRemainder(dividingBy: 1), saturation: 0.65, brightness: 0.45)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .overlay {
                Text(Self.initials(of: title))
                    .font(.system(size: geo.size.width * 0.36, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .minimumScaleFactor(0.5)
                    .padding(geo.size.width * 0.1)
            }
        }
    }

    /// Stable across launches (Swift's hashValue is not), from 0 to 1.
    static func hue(for title: String) -> Double {
        var hash: UInt64 = 5381
        for byte in title.lowercased().utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return Double(hash % 360) / 360
    }

    /// "BBC Radio 1" → "BR", "KEXP-FM" → "KF", "dublab" → "DU", "101 Christmas Songs" → "1C".
    static func initials(of title: String) -> String {
        let words = title.split { !$0.isLetter && !$0.isNumber }
        switch words.count {
        case 0: return "♪"
        case 1: return String(words[0].prefix(2)).uppercased()
        default: return (String(words[0].prefix(1)) + String(words[1].prefix(1))).uppercased()
        }
    }
}
