import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case home
    case chat
    case agents
    case workspace
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .chat: return "Chat"
        case .agents: return "Agents"
        case .workspace: return "Workspace"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: return "square.grid.2x2.fill"
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .agents: return "point.3.connected.trianglepath.dotted"
        case .workspace: return "folder.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject private var app: AppState
    @State private var selection: MainTab = .home

    private var tabs: [MainTab] {
        app.usingDirectAI ? [.chat, .agents, .workspace, .settings] : MainTab.allCases
    }

    var body: some View {
        TabView(selection: $selection) {
            if !app.usingDirectAI {
                NavigationStack {
                    HomeView(selection: $selection)
                }
                .tabItem { Label(MainTab.home.title, systemImage: MainTab.home.icon) }
                .tag(MainTab.home)
            }

            NavigationStack {
                ChatView()
            }
            .tabItem { Label(MainTab.chat.title, systemImage: MainTab.chat.icon) }
            .tag(MainTab.chat)

            NavigationStack {
                AgentsView()
            }
            .tabItem { Label(MainTab.agents.title, systemImage: MainTab.agents.icon) }
            .tag(MainTab.agents)

            NavigationStack {
                WorkspaceView()
            }
            .tabItem { Label(MainTab.workspace.title, systemImage: MainTab.workspace.icon) }
            .tag(MainTab.workspace)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label(MainTab.settings.title, systemImage: MainTab.settings.icon) }
            .tag(MainTab.settings)
        }
        .tint(Theme.purpleBright)
        .onChange(of: app.usingDirectAI) { direct in
            if direct {
                selection = .chat
            } else if selection == .chat {
                selection = .home
            }
        }
        .onChange(of: tabs) { available in
            if !available.contains(selection), let first = available.first {
                selection = first
            }
        }
        .sheet(isPresented: $app.isCommandPalettePresented) {
            CommandPaletteView()
                .environmentObject(app)
        }
    }
}

/// Toolbar button used on every top-level screen.
struct CommandPaletteButton: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Button {
            app.openCommandPalette()
        } label: {
            Image(systemName: "command")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.purpleBright)
        }
        .accessibilityLabel("Command Palette")
    }
}

extension View {
    func commandPaletteToolbar() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                CommandPaletteButton()
            }
        }
    }
}
