import SwiftUI
import UIKit
import AntigravityCore

struct BrowserView: View {
    @EnvironmentObject private var app: AppState

    @State private var url = "https://example.com"
    @State private var page: PageResult?
    @State private var loading = false
    @State private var errorText: String?
    @State private var history: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            addressBar
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let errorText {
                        ErrorBanner(message: errorText) { self.errorText = nil }
                    }
                    if loading {
                        LoadingRow(label: "Đang tải trang…")
                    }
                    if let page {
                        pageCard(page)
                    } else if !loading {
                        EmptyStateView(
                            icon: "safari",
                            title: "Browser reader",
                            message: "Gateway tải HTML, bỏ script rồi trả text sạch. Chặn SSRF tới localhost, IP nội bộ và metadata cloud."
                        )
                        historyCard
                    }
                }
                .padding(14)
            }
        }
    }

    private var addressBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(Theme.teal)
                TextField("https://…", text: $url)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .onSubmit { Task { await load() } }
                if loading {
                    ProgressView().controlSize(.small).tint(Theme.purpleBright)
                } else {
                    Button {
                        Task { await load() }
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(Theme.purpleBright)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))

            if !history.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(history, id: \.self) { item in
                            Button {
                                url = item
                                Task { await load() }
                            } label: {
                                Text(item.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: ""))
                                    .font(.caption2)
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(Theme.surfaceHigh))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Theme.surface.opacity(0.85))
    }

    private func pageCard(_ page: PageResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "doc.richtext")
                            .foregroundStyle(Theme.teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(page.title.isEmpty ? "(không có tiêu đề)" : page.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(page.finalUrl)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(2)
                        }
                        Spacer()
                        StatusBadge(text: "HTTP \(page.status)", color: page.status < 400 ? Theme.success : Theme.warning)
                    }
                    HStack(spacing: 8) {
                        Button {
                            UIPasteboard.general.string = page.text
                            app.showToast("Đã copy nội dung", style: .success)
                        } label: {
                            Label("Copy text", systemImage: "doc.on.doc")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        Button {
                            UIPasteboard.general.string = page.finalUrl
                            if let url = URL(string: page.finalUrl) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Label("Mở Safari", systemImage: "safari")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(SecondaryButtonStyle(tint: Theme.teal))
                        Spacer()
                    }
                }
            }
            if page.truncated {
                Text("Nội dung đã bị cắt bớt do giới hạn kích thước.")
                    .font(.caption2)
                    .foregroundStyle(Theme.warning)
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: "Nội dung", subtitle: page.contentType, icon: "text.alignleft")
                Text(page.text.isEmpty ? "(trang không có text đọc được)" : page.text)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Theme.surface.opacity(0.9)))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            }
        }
    }

    private var historyCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "Đã đọc", icon: "clock")
            if history.isEmpty {
                Text("Chưa có trang nào.")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            } else {
                ForEach(history, id: \.self) { item in
                    Button {
                        url = item
                        Task { await load() }
                    } label: {
                        Text(item)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(Theme.purpleBright)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func load() async {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        loading = true
        errorText = nil
        defer { loading = false }
        do {
            let result = try await app.api.fetchPage(url: trimmed)
            page = result
            url = result.finalUrl
            history.removeAll { $0 == result.finalUrl }
            history.insert(result.finalUrl, at: 0)
            if history.count > 6 { history.removeLast() }
        } catch {
            page = nil
            errorText = AppState.message(for: error)
        }
    }
}
