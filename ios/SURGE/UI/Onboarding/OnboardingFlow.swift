import SwiftUI

struct OnboardingFlow: View {
    @State private var page = 0
    @AppStorage("onboarding_complete") private var onboardingComplete = false

    var body: some View {
        TabView(selection: $page) {
            OnboardingPageView(
                systemImage: "waveform.path.ecg",
                title: "Music that moves with you",
                description: "SURGE adapts your soundtrack in real time to match your pace — run, ride, or drive.",
                tag: 0
            )
            OnboardingPageView(
                systemImage: "person.wave.2",
                title: "Your own hype man",
                description: "An AI voice coach fires up the right words at the right moment. Or silence. Your call.",
                tag: 1
            )
            PermissionsPageView(tag: 2, onComplete: {
                onboardingComplete = true
            })
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .ignoresSafeArea()
    }
}

private struct OnboardingPageView: View {
    let systemImage: String
    let title: String
    let description: String
    let tag: Int

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: systemImage)
                .font(.system(size: 72, weight: .thin))
                .foregroundStyle(.white)
            Text(title)
                .font(.title.bold())
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(description)
                .font(.body)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .tag(tag)
    }
}

private struct PermissionsPageView: View {
    let tag: Int
    let onComplete: () -> Void

    @State private var locationGranted = false
    @State private var healthGranted = false

    var body: some View {
        VStack(spacing: 32) {
            Spacer()
            Image(systemName: "lock.shield")
                .font(.system(size: 72, weight: .thin))
                .foregroundStyle(.white)
            Text("A few permissions")
                .font(.title.bold())
                .foregroundStyle(.white)
            Text("SURGE needs location to track your speed and Health for workout data. Nothing leaves your device without your consent.")
                .font(.body)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
            Button(action: requestPermissionsAndContinue) {
                Text("Allow & Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.white)
                    .foregroundStyle(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 32)
            }
            .padding(.bottom, 48)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .tag(tag)
    }

    private func requestPermissionsAndContinue() {
        // Actual permission request handled by SpeedInputModule.start()
        // and HealthKitService.requestAuthorization() on first session.
        // Tapping here just advances past onboarding.
        onComplete()
    }
}
