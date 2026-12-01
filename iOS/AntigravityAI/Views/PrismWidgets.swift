import SwiftUI
import AntigravityCore

/// Reasoning / thought preset inspired by Obsidian Prism's Dual-Mode Thought Suite.
enum PrismThoughtMode: String, CaseIterable, Identifiable {
    case fast = "Nhanh"
    case balanced = "Cân bằng"
    case deep = "Sâu"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .fast: return "bolt.fill"
        case .balanced: return "sparkles"
        case .deep: return "brain.head.profile"
        }
    }

    var temperature: Double {
        switch self {
        case .fast: return 0.25
        case .balanced: return 0.55
        case .deep: return 0.85
        }
    }

    var maxTokens: Int {
        switch self {
        case .fast: return 900
        case .balanced: return 1600
        case .deep: return 3000
        }
    }
}

/// Live optical context vial showing estimated tokens used vs context window.
struct PrismContextVial: View {
    let usedTokens: Int
    let maxTokens: Int

    private var ratio: Double {
        guard maxTokens > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedTokens) / Double(maxTokens)))
    }

    private var fillColor: Color {
        if ratio > 0.85 { return Theme.danger }
        if ratio > 0.6 { return Theme.warning }
        return Theme.teal
    }

    var body: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Theme.backgroundDeep)
                    .frame(width: 14, height: 24)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(Theme.borderStrong, lineWidth: 1)
                    )
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fillColor.gradient)
                    .frame(width: 10, height: max(3, CGFloat(ratio) * 20))
                    .padding(.bottom, 2)
                    .animation(Theme.prismSpring, value: ratio)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("CONTEXT VIAL")
                    .font(.system(size: 8, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(Theme.textTertiary)
                Text("\(formatTokens(usedTokens)) / \(formatTokens(maxTokens))")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.text)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.prismGlass)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
    }

    private func formatTokens(_ count: Int) -> String {
        if count >= 1000 {
            return String(format: "%.1fk", Double(count) / 1000.0)
        }
        return "\(count)"
    }
}

/// Compact optical thought-mode selector.
struct PrismThoughtBar: View {
    @Binding var mode: PrismThoughtMode

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PrismThoughtMode.allCases) { item in
                Button {
                    withAnimation(Theme.prismSpring) {
                        mode = item
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: item.icon)
                            .font(.system(size: 10, weight: .semibold))
                        Text(item.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .foregroundStyle(mode == item ? Theme.backgroundDeep : Theme.textSecondary)
                    .background(
                        Capsule()
                            .fill(mode == item ? AnyShapeStyle(Theme.prismGradient) : AnyShapeStyle(Color.clear))
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Theme.prismGlass))
        .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
    }
}

/// Animated optical mascot badge that reacts to AI state.
struct PrismMascotView: View {
    let isStreaming: Bool
    let hasError: Bool

    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .fill((hasError ? Theme.danger : (isStreaming ? Theme.purpleBright : Theme.teal)).opacity(0.22))
                .frame(width: 30, height: 30)
                .scaleEffect(isStreaming && pulse ? 1.25 : 1.0)
                .animation(isStreaming ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default, value: pulse)

            Image(systemName: hasError ? "exclamationmark.triangle.fill" : (isStreaming ? "waveform.circle.fill" : "sparkles"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(hasError ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.prismGradient))
        }
        .onAppear { pulse = true }
    }
}
