import MemPulseCore
import SwiftUI

enum MemTheme {
    static func pressureColor(for level: MemoryPressureLevel, pressurePercent: Int) -> Color {
        switch level {
        case .critical:
            return Color(red: 0.94, green: 0.27, blue: 0.27)
        case .warning:
            return Color(red: 0.96, green: 0.62, blue: 0.04)
        case .normal:
            if pressurePercent >= 75 {
                return Color(red: 0.96, green: 0.62, blue: 0.04)
            }
            return Color(red: 0.13, green: 0.77, blue: 0.45)
        }
    }

    static let appMemory = Color(red: 0.23, green: 0.51, blue: 0.96)
    static let wiredMemory = Color(red: 0.96, green: 0.55, blue: 0.16)
    static let compressedMemory = Color(red: 0.66, green: 0.38, blue: 0.95)
    static let cachedFiles = Color(red: 0.16, green: 0.74, blue: 0.53)
    static let freeMemory = Color.secondary.opacity(0.24)
    static let swapAccent = Color(red: 0.95, green: 0.45, blue: 0.24)
}

struct GlassCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary.opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
    }
}

extension View {
    func memCard() -> some View {
        modifier(GlassCardModifier())
    }
}
