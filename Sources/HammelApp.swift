import SwiftUI

// MARK: - App delegate (background downloads)

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppPaths.prepare()
        _ = DownloadManager.shared      // re-attaches to downloads that kept running in the background
        return true
    }
}

// MARK: - App color

enum AppColor: String, CaseIterable {
    case original, blue, pink, green, purple
    var color: Color {
        switch self {
        case .original: return .orange
        case .blue: return .blue
        case .pink: return .pink
        case .green: return .green
        case .purple: return .purple
        }
    }
    var localizedName: String { "color_\(self)".localized() }
}

struct AppColorKey: EnvironmentKey { static let defaultValue: Color = .orange }
extension EnvironmentValues {
    var appColor: Color {
        get { self[AppColorKey.self] }
        set { self[AppColorKey.self] = newValue }
    }
}

// MARK: - Main App

@main
struct HammelApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("appTheme") private var appTheme = "system"
    @AppStorage("appColor") private var appColor = AppColor.original.rawValue
    @AppStorage("hasSeenOnboarding") private var hasSeenOnboarding = false
    @StateObject private var localizer = Localizer.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if hasSeenOnboarding {
                    ContentView()
                } else {
                    OnboardingView(hasSeenOnboarding: $hasSeenOnboarding)
                }
            }
            .preferredColorScheme(colorScheme)
            .environment(\.appColor, AppColor(rawValue: appColor)?.color ?? .orange)
            .environmentObject(localizer)
            .onOpenURL { url in IncomingLink.shared.handle(url: url) }
            .onAppear { IncomingLink.shared.checkClipboard() }
            .onChange(of: scenePhase) { phase in
                if phase == .active { IncomingLink.shared.checkClipboard() }
            }
        }
    }

    private var colorScheme: ColorScheme? {
        switch appTheme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
}

// MARK: - Tabs

struct ContentView: View {
    @Environment(\.appColor) var appColor
    @EnvironmentObject var localizer: Localizer
    @ObservedObject private var downloads = DownloadManager.shared
    @ObservedObject private var player = PlayerManager.shared
    /// The selected tab lives here, so changing the language (which rebuilds the tab titles) never jumps to another tab.
    @State private var tab = 0

    var body: some View {
        ZStack {
            TabView(selection: $tab) {
                SearchView()
                    .miniPlayerInset()
                    .tabItem { Label("search_tab".localized(), systemImage: "magnifyingglass") }
                    .tag(0)
                DownloadsView()
                    .miniPlayerInset()
                    .tabItem { Label("downloads_tab".localized(), systemImage: "arrow.down.circle") }
                    .badge(downloads.activeCount)
                    .tag(1)
                SettingsView()
                    .miniPlayerInset()
                    .tabItem { Label("settings_tab".localized(), systemImage: "slider.horizontal.3") }
                    .tag(2)
            }
            .accentColor(appColor)

            // The full player slides up over the tabs, and follows your finger when you pull it down.
            if player.showFull {
                FullPlayerView()
                    .environment(\.appColor, appColor)
                    .environmentObject(localizer)
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.88), value: player.showFull)
        .onReceive(IncomingLink.shared.$pending) { link in
            if link != nil { tab = 0 }   // a shared / copied link always lands in the search tab
        }
    }
}
