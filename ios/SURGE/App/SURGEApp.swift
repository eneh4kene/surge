import SwiftUI
import Sentry

@main
struct SURGEApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var isOnboarded = UserDefaults.standard.bool(forKey: "onboarding_complete")

    var body: some View {
        if isOnboarded {
            HomeView()
        } else {
            OnboardingFlow()
        }
    }
}
