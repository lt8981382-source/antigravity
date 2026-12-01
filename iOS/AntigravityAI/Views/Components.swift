import SwiftUI
import UIKit

// MARK: - Background

struct AppBackground: View {
    @State private var drift = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            RadialGradient(
                colors: [Theme.purple.opacity(0.30), .clear],
                center: .topLeading,
                startRadius: 10,
                endRadius: 420
            )
            .offset(x: drift ? 40 : -30, y: drift ? -20 : 30)
            .ignoresSafeArea()
            RadialGradient(
                colors: [Theme.pink.opacity(0.18), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 460
            )
            .offset(x: drift ? -20 : 30, y: drift ? 30 : -10)
            .ignoresSafeArea()
            LinearGradient(
                colors: [Theme.backgroundDeep.opacity(0.2), Theme.background.opacity(0.85)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 7).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
    }
}

struct ScreenModifier: ViewModifier {
    func body(content: Content) -> some View {
        ZStack {
            AppBackground()
            content
        }
        .tint(Theme.purpleBright)
    }
}

extension View {
    func screenBackground() -> some View { modifier(ScreenModifier()) }
}

// MARK: - Cards & labels

struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .fill(Theme.surface.opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
    }
}

struct SectionTitle: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let icon {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.purpleBright)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased())
                    .font(.caption.weight(.bold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textSecondary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer()
        }
    }
}

struct StatusBadge: View {
    let text: String
    var color: Color
    var filled: Bool = false

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(filled ? Theme.backgroundDeep : color)
            .background(
                Capsule().fill(filled ? color : color.opacity(0.14))
            )
            .overlay(Capsule().stroke(color.opacity(filled ? 0 : 0.35), lineWidth: 1))
    }
}

struct KeyValueRow: View {
    let key: String
    let value: String
    var mono: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(key)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 104, alignment: .leading)
            Text(value)
                .font(mono ? .system(.caption, design: .monospaced) : .caption)
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Theme.purple.opacity(0.16))
                    .frame(width: 68, height: 68)
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Theme.purpleBright)
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(Theme.text)
            Text(message)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 24)
    }
}

struct LoadingRow: View {
    var label: String = "Đang tải…"
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().tint(Theme.purpleBright)
            Text(label)
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }
}

struct ErrorBanner: View {
    let message: String
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.warning)
            Text(message)
                .font(.footnote)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.warning.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.warning.opacity(0.35), lineWidth: 1)
        )
    }
}

// MARK: - Buttons

struct PrimaryButtonStyle: ButtonStyle {
    var fullWidth: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.backgroundDeep)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.brandGradient)
                    .opacity(configuration.isPressed ? 0.75 : 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var fullWidth: Bool = false
    var tint: Color = Theme.purpleBright

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(configuration.isPressed ? 0.24 : 0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(tint.opacity(0.3), lineWidth: 1)
            )
    }
}

struct IconButton: View {
    let systemName: String
    var tint: Color = Theme.purpleBright
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(Circle().fill(tint.opacity(0.12)))
                .overlay(Circle().stroke(tint.opacity(0.25), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Markdown-ish renderer

struct MarkdownBlock: Identifiable {
    enum Kind: Equatable {
        case paragraph(String)
        case code(language: String?, body: String)
    }

    let id = UUID()
    let kind: Kind

    static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var buffer = ""
        var inCode = false
        var language: String?
        var codeLines: [String] = []

        func flushParagraph() {
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { blocks.append(MarkdownBlock(kind: .paragraph(trimmed))) }
            buffer = ""
        }

        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if inCode {
                    blocks.append(MarkdownBlock(kind: .code(language: language, body: codeLines.joined(separator: "\n"))))
                    codeLines = []
                    language = nil
                    inCode = false
                } else {
                    flushParagraph()
                    let tag = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    language = tag.isEmpty ? nil : tag
                    inCode = true
                }
                continue
            }
            if inCode {
                codeLines.append(line)
            } else {
                buffer += line + "\n"
            }
        }
        if inCode {
            blocks.append(MarkdownBlock(kind: .code(language: language, body: codeLines.joined(separator: "\n"))))
        }
        flushParagraph()
        return blocks
    }
}

struct MarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(MarkdownBlock.parse(text)) { block in
                switch block.kind {
                case .paragraph(let value):
                    Text(Self.attributed(value))
                        .font(.callout)
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                case .code(let language, let body):
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(language ?? "code")
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Theme.textTertiary)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = body
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.caption2)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            Text(body)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Theme.text)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Theme.backgroundDeep.opacity(0.75))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(Theme.border, lineWidth: 1)
                    )
                }
            }
        }
    }

    static func attributed(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

// MARK: - Code / output console

struct ConsoleView: View {
    let text: String
    var maxHeight: CGFloat = 320

    var body: some View {
        ScrollView([.vertical, .horizontal], showsIndicators: true) {
            Text(text.isEmpty ? "(không có output)" : text)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(text.isEmpty ? Theme.textTertiary : Theme.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .frame(maxHeight: maxHeight)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.backgroundDeep.opacity(0.8))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.border, lineWidth: 1)
        )
    }
}

// MARK: - Toast

struct Toast: Identifiable, Equatable {
    enum Style: Equatable {
        case success
        case error
        case info
    }

    let id = UUID()
    let message: String
    let style: Style

    var color: Color {
        switch style {
        case .success: return Theme.success
        case .error: return Theme.danger
        case .info: return Theme.purpleBright
        }
    }

    var icon: String {
        switch style {
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }
}

struct ToastView: View {
    let toast: Toast

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.icon)
                .foregroundStyle(toast.color)
            Text(toast.message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.text)
                .lineLimit(3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.surfaceHigh)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(toast.color.opacity(0.4), lineWidth: 1)
        )
        .shadow(color: toast.color.opacity(0.25), radius: 16, y: 6)
        .padding(.horizontal, 20)
    }
}
