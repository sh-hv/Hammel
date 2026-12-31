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
    /// The selected tab lives here, so changing the language (which rebuilds the tab titles) never jumps to another tab.
    @State private var tab = 0

    private func page<V: View>(_ index: Int, @ViewBuilder content: () -> V) -> some View {
        content()
            .opacity(tab == index ? 1 : 0)
            .animation(.easeOut(duration: 0.2), value: tab)
            .allowsHitTesting(tab == index)
            .accessibilityHidden(tab != index)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // All three screens stay alive so each keeps its scroll position and typed text.
            ZStack {
                page(0) { SearchView() }
                page(1) { DownloadsView() }
                page(2) { SettingsView() }
            }
            Dock(tab: $tab, badge: downloads.activeCount)
                .ignoresSafeArea(.keyboard)
        }
        .accentColor(appColor)
        .onChange(of: tab) { t in
            if t == 1 { downloads.pruneMissingFiles() }
        }
        .onAppear { PlayerPresenter.shared.install() }     // the full player is a UIKit screen laid over the whole window
        .onReceive(IncomingLink.shared.$pending) { link in
            if link != nil { tab = 0 }   // a shared / copied link always lands in the search tab
        }
    }
}
