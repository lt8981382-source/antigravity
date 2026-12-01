import SwiftUI

/// Splash is shown for exactly 3 seconds on every cold start and never again
/// when switching tabs (the tab bar lives inside `MainTabView`).
struct SplashView: View {
    @State private var progress: CGFloat = 0
    @State private var glow = false
    @State private var appeared = false

    var body: some View {
        ZStack {
            AppBackground()

            VStack(spacing: 0) {
                Spacer()

                logo
                    .padding(.bottom, 34)

                Text("ANTIGRAVITY AI")
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .tracking(3.5)
                    .foregroundStyle(Theme.brandGradient)
                    .shadow(color: Theme.purple.opacity(0.55), radius: 18)

                Text("by dang van an - dvamod2k15")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.top, 6)

                Text("MOBILE FULL EDITION")
                    .font(.caption2.weight(.bold))
                    .tracking(4)
                    .foregroundStyle(Theme.purpleBright.opacity(0.9))
                    .padding(.top, 14)

                progressSection
                    .padding(.top, 40)

                Text("Initializing workspace…")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.top, 12)

                Spacer()

                Text("v1.0.0 · iOS 16+ · SwiftUI")
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary.opacity(0.8))
                    .padding(.bottom, 30)
            }
            .padding(.horizontal, 36)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 12)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.7)) { appeared = true }
            withAnimation(.linear(duration: 3.0)) { progress = 1 }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { glow = true }
        }
    }

    private var logo: some View {
        ZStack {
            Circle()
                .fill(Theme.purpleGlow)
                .frame(width: 260, height: 260)
                .scaleEffect(glow ? 1.08 : 0.92)
                .opacity(glow ? 0.95 : 0.6)

            Circle()
                .stroke(Theme.purple.opacity(0.35), lineWidth: 1)
                .frame(width: 150, height: 150)
                .rotation3DEffect(.degrees(62), axis: (x: 1, y: 0, z: 0))
                .rotationEffect(.degrees(glow ? 18 : -12))

            Circle()
                .stroke(Theme.pink.opacity(0.3), lineWidth: 1)
                .frame(width: 178, height: 178)
                .rotation3DEffect(.degrees(-58), axis: (x: 1, y: 0.4, z: 0))
                .rotationEffect(.degrees(glow ? -14 : 10))

            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Theme.surfaceHigh)
                .frame(width: 96, height: 96)
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .stroke(Theme.brandGradient, lineWidth: 1.5)
                )
                .overlay(
                    Image(systemName: "sparkles")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(Theme.brandGradient)
                        .shadow(color: Theme.purpleBright.opacity(0.8), radius: 12)
                )
                .shadow(color: Theme.purple.opacity(0.6), radius: glow ? 26 : 14)
                .rotationEffect(.degrees(glow ? 3 : -3))
        }
        .frame(height: 260)
    }

    private var progressSection: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.surfaceHigh)
                    Capsule()
                        .fill(Theme.brandGradient)
                        .frame(width: max(6, geo.size.width * progress))
                        .shadow(color: Theme.purpleBright.opacity(0.8), radius: 8)
                }
            }
            .frame(height: 5)
            .overlay(
                Capsule().stroke(Theme.border, lineWidth: 1)
            )

            HStack {
                Text("Booting core")
                Spacer()
                Text("\(Int(progress * 100))%")
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
            .foregroundStyle(Theme.textTertiary)
        }
    }
}
