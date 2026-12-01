import SwiftUI
import UIKit

struct LoginView: View {
    private enum Mode: String, CaseIterable {
        case login = "Đăng nhập"
        case register = "Tạo tài khoản"
    }

    @EnvironmentObject private var app: AppState
    @State private var mode: Mode = .login
    @State private var email = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var serverURL: String = ""
    @State private var showServerField = false
    @State private var showDirectInfo = false
    @State private var showGoogleSetup = false
    @State private var googleClientIdInput = ""
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case server, email, password, name
    }

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                VStack(spacing: 24) {
                    header
                    modePicker
                    credentialsCard
                    if let error = app.lastError {
                        ErrorBanner(message: error) { app.clearError() }
                    }
                    actions
                    directModeCard
                    footer
                }
                .padding(.horizontal, 22)
                .padding(.top, 36)
                .padding(.bottom, 40)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            if serverURL.isEmpty { serverURL = app.baseURLString }
            if googleClientIdInput.isEmpty { googleClientIdInput = app.googleConfig.clientId }
        }
        .sheet(isPresented: $showGoogleSetup) {
            NavigationStack {
                Form {
                    Section {
                        TextField("xxx.apps.googleusercontent.com", text: $googleClientIdInput)
                            .font(.system(.footnote, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("Google OAuth Client ID (iOS)")
                    } footer: {
                        Text("Tạo miễn phí tại Google Cloud Console → Credentials → Create OAuth client ID (iOS). Token được lưu trong Keychain.")
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Theme.background)
                .navigationTitle("Đăng nhập Google")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Huỷ") { showGoogleSetup = false }
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Tiếp tục") {
                            var cfg = app.googleConfig
                            cfg.clientId = googleClientIdInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            app.saveGoogleConfig(cfg)
                            showGoogleSetup = false
                            Task { _ = await app.signInWithGoogle() }
                        }
                        .foregroundStyle(Theme.purpleBright)
                        .disabled(!googleClientIdInput.contains(".apps.googleusercontent.com"))
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private var header: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Theme.purpleGlow)
                    .frame(width: 150, height: 150)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Theme.surfaceHigh)
                    .frame(width: 78, height: 78)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(Theme.brandGradient, lineWidth: 1.5)
                    )
                    .overlay(
                        Image(systemName: "sparkles")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(Theme.brandGradient)
                    )
            }
            .frame(height: 120)

            Text("ANTIGRAVITY AI")
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .tracking(2.5)
                .foregroundStyle(Theme.brandGradient)

            Text("by dang van an - dvamod2k15")
                .font(.caption.weight(.medium))
                .foregroundStyle(Theme.textSecondary)

            Text("Kết nối gateway của bạn, hoặc dùng Direct AI với API key lưu trong Keychain.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
                .padding(.top, 2)

            HStack(spacing: 8) {
                Circle()
                    .fill(app.gatewayStatus.color)
                    .frame(width: 7, height: 7)
                Text(app.gatewayStatus.label)
                    .font(.caption2)
                    .foregroundStyle(Theme.textSecondary)
                Button {
                    Task { await app.refreshHealth() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.purpleBright)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.surface.opacity(0.8)))
            .overlay(Capsule().stroke(Theme.border, lineWidth: 1))
        }
    }

    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach(Mode.allCases, id: \.self) { item in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { mode = item }
                    app.clearError()
                } label: {
                    Text(item.rawValue)
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .foregroundStyle(mode == item ? Theme.backgroundDeep : Theme.textSecondary)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(mode == item ? AnyShapeStyle(Theme.brandGradient) : AnyShapeStyle(Color.clear))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Theme.surface)
        )
    }

    private var credentialsCard: some View {
        Card(padding: 18) {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Gateway URL")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                    HStack(spacing: 8) {
                        Image(systemName: "server.rack")
                            .font(.footnote)
                            .foregroundStyle(Theme.purpleBright)
                        TextField("http://192.168.1.10:8787", text: $serverURL)
                            .font(.system(.subheadline, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .focused($focus, equals: .server)
                            .onSubmit {
                                app.updateBaseURL(serverURL)
                            }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.backgroundDeep.opacity(0.6)))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
                    Text("Backend zero-dependency chạy bằng `node src/server.ts`. iPhone và máy chủ phải cùng mạng, hoặc dùng HTTPS công khai.")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                }

                if mode == .register {
                    field(title: "Tên hiển thị (tuỳ chọn)", icon: "person", text: $displayName, field: .name, secure: false, keyboard: .default)
                }

                field(title: "Email", icon: "envelope", text: $email, field: .email, secure: false, keyboard: .emailAddress)
                field(title: "Mật khẩu", icon: "lock", text: $password, field: .password, secure: true, keyboard: .default)
            }
        }
    }

    private func field(
        title: String,
        icon: String,
        text: Binding<String>,
        field: Field,
        secure: Bool,
        keyboard: UIKeyboardType
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.footnote)
                    .foregroundStyle(Theme.purpleBright)
                    .frame(width: 18)
                if secure {
                    SecureField("••••••••", text: text)
                        .textContentType(mode == .register ? .newPassword : .password)
                        .focused($focus, equals: field)
                } else {
                    TextField("", text: text)
                        .keyboardType(keyboard)
                        .textInputAutocapitalization(keyboard == .emailAddress ? .never : .sentences)
                        .autocorrectionDisabled(keyboard == .emailAddress)
                        .focused($focus, equals: field)
                }
            }
            .font(.subheadline)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Theme.backgroundDeep.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 1))
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                submit()
            } label: {
                HStack(spacing: 8) {
                    if app.isBusy {
                        ProgressView().tint(Theme.backgroundDeep)
                    } else {
                        Image(systemName: mode == .login ? "arrow.right.circle.fill" : "person.crop.circle.badge.plus")
                    }
                    Text(mode == .login ? "Đăng nhập" : "Tạo tài khoản")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle(fullWidth: true))
            .disabled(app.isBusy)

            Button {
                app.updateBaseURL(serverURL)
                Task { await app.refreshHealth() }
            } label: {
                Label("Kiểm tra kết nối", systemImage: "antenna.radiowaves.left.and.right")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(SecondaryButtonStyle(fullWidth: true))
        }
    }

    private var directModeCard: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "iphone.gen3")
                        .foregroundStyle(Theme.teal)
                    Text("Dùng trực tiếp trên iPhone (không cần server)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                }
                Text("Chat AI + Local Workspace (lưu file thật trên iPhone) + Local Terminal & chạy JS + Local Coding Agent. Có thể đăng nhập Google OAuth hoặc dùng ngay với API key lưu trong Keychain.")
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button {
                        if app.googleConfig.isConfigured {
                            Task { _ = await app.signInWithGoogle() }
                        } else {
                            googleClientIdInput = app.googleConfig.clientId
                            showGoogleSetup = true
                        }
                    } label: {
                        Label("Đăng nhập Google", systemImage: "g.circle.fill")
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.purpleBright))

                    Button {
                        app.enableDirectMode()
                    } label: {
                        Label("Vào Direct AI", systemImage: "bolt.fill")
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: Theme.teal))
                }
            }
        }
    }

    private var footer: some View {
        Text("Antigravity AI Mobile – Full Edition · Không hardcode API key · Không vượt quota nhà cung cấp")
            .font(.caption2)
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.textTertiary)
            .padding(.top, 4)
    }

    private func submit() {
        focus = nil
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty, !password.isEmpty else {
            app.lastError = "Nhập email và mật khẩu."
            return
        }
        app.updateBaseURL(serverURL)
        Task {
            if mode == .login {
                _ = await app.login(email: cleanEmail, password: password)
            } else {
                _ = await app.register(
                    email: cleanEmail,
                    password: password,
                    displayName: displayName.isEmpty ? nil : displayName
                )
            }
        }
    }
}
