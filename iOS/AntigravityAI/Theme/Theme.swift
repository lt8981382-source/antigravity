import SwiftUI

/// Dark purple "Antigravity" palette. Single source of truth for the app.
enum Theme {
    static let background = Color(hex: 0x0A0612)
    static let backgroundDeep = Color(hex: 0x06040C)
    static let surface = Color(hex: 0x151024)
    static let surfaceHigh = Color(hex: 0x1E1633)
    static let surfaceSoft = Color(hex: 0x241A3D)
    static let border = Color.white.opacity(0.08)
    static let borderStrong = Color.white.opacity(0.16)

    static let purple = Color(hex: 0x8B5CF6)
    static let purpleBright = Color(hex: 0xC084FC)
    static let pink = Color(hex: 0xF472B6)
    static let indigo = Color(hex: 0x6366F1)
    static let text = Color(hex: 0xF6F3FF)
    static let textSecondary = Color(hex: 0xA9A0C4)
    static let textTertiary = Color(hex: 0x6F6688)

    static let success = Color(hex: 0x34D399)
    static let warning = Color(hex: 0xFBBF24)
    static let danger = Color(hex: 0xF87171)
    static let info = Color(hex: 0x60A5FA)
    static let teal = Color(hex: 0x2DD4BF)

    static let brandGradient = LinearGradient(
        colors: [Color(hex: 0xC084FC), Color(hex: 0x8B5CF6), Color(hex: 0xF472B6)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let purpleGlow = RadialGradient(
        colors: [purple.opacity(0.55), purple.opacity(0.0)],
        center: .center,
        startRadius: 4,
        endRadius: 160
    )

    static let prismGradient = LinearGradient(
        colors: [Color(hex: 0x38BDF8), Color(hex: 0x8B5CF6), Color(hex: 0xF472B6)],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let prismGlass = Color(hex: 0x120D1E).opacity(0.78)
    static let prismSpring = Animation.spring(response: 0.42, dampingFraction: 0.78)

    static let cornerRadius: CGFloat = 18

    static func capabilityColor(_ capability: String) -> Color {
        switch capability {
        case "provider": return purple
        case "project": return info
        case "git": return warning
        case "network": return teal
        case "unsupported": return danger
        default: return textSecondary
        }
    }

    static func capabilityLabel(_ capability: String) -> String {
        switch capability {
        case "provider": return "AI"
        case "project": return "Project"
        case "git": return "Git"
        case "network": return "Network"
        case "unsupported": return "Không hỗ trợ"
        default: return "Core"
        }
    }

    static func statusColor(_ status: String) -> Color {
        switch status {
        case "ok", "completed", "online": return success
        case "queued", "running", "awaiting_approval": return warning
        case "needs_config", "needs_project", "needs_confirm", "blocked": return warning
        case "failed", "error", "cancelled", "offline", "unsupported": return danger
        default: return textSecondary
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}
