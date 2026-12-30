import SwiftUI

// MARK: - App delegate (background downloads)

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        AppPaths.prepare()
        _ = DownloadManager.shared      // re-attaches to downloads that kept running in the background
        return true
    }
}

// MARK: - App color (monochrome: black in light mode, white in dark mode)

struct AppColorKey: EnvironmentKey { static let defaultValue: Color = .primary }
extension EnvironmentValues {
    var appColor: Color {
        get { self[AppColorKey.self] }
        set { self[AppColorKey.self] = newValue }
    }
}

/// A switch that stays readable with a black or white accent.
struct MonoToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Capsule()
                .fill(configuration.isOn ? Color.primary : Color(.systemGray4))
                .frame(width: 51, height: 31)
                .overlay(Circle().fill(Color(.systemBackground)).padding(2),
                         alignment: configuration.isOn ? .trailing : .leading)
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.18)) { configuration.isOn.toggle() }
                }
        }
    }
}

// MARK: - Main App

@main
struct HammelApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage("appTheme") private var appTheme = "system"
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
            .accentColor(.primary)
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
        .onAppear { PlayerPresenter.shared.install() }     // the full player is a UIKit screen laid over the whole window
        .onReceive(IncomingLink.shared.$pending) { link in
            if link != nil { tab = 0 }   // a shared / copied link always lands in the search tab
        }
    }
}
