import SwiftUI

@main
struct AntigravityAIApp: App {
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .preferredColorScheme(.dark)
                .tint(Theme.purpleBright)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        ZStack {
            switch app.phase {
            case .splash:
                SplashView()
                    .transition(.opacity)
            case .login:
                LoginView()
                    .transition(.opacity)
            case .ready:
                MainTabView()
                    .transition(.opacity)
            }

            if let toast = app.toast {
                VStack {
                    Spacer()
                    ToastView(toast: toast)
                        .padding(.bottom, 92)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .ignoresSafeArea(.keyboard)
                .allowsHitTesting(false)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: app.toast)
            }
        }
        .task {
            await app.boot()
        }
        .animation(.easeInOut(duration: 0.4), value: app.phase)
    }
}
