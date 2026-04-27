import UIKit
import CarPlay
import Sentry
import PostHog
import RevenueCat

class AppDelegate: NSObject, UIApplicationDelegate, CPApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        configureSentry()
        configurePostHog()
        configureRevenueCat()
        return true
    }

    // MARK: - CarPlay

    func application(
        _ application: UIApplication,
        didConnectCarInterfaceController interfaceController: CPInterfaceController,
        to window: CPWindow
    ) {
        SurgeCarPlayDelegate.shared.connect(interfaceController: interfaceController)
    }

    func application(
        _ application: UIApplication,
        didDisconnectCarInterfaceController interfaceController: CPInterfaceController,
        from window: CPWindow
    ) {
        SurgeCarPlayDelegate.shared.disconnect()
    }

    // MARK: - Configuration

    private func configureSentry() {
        SentrySDK.start { options in
            options.dsn = Config.sentryDsn
            options.tracesSampleRate = 0.2
            options.profilesSampleRate = 0.1
            options.environment = Config.environment
        }
    }

    private func configurePostHog() {
        let config = PostHogConfig(apiKey: Config.postHogApiKey)
        config.captureApplicationLifecycleEvents = true
        PostHogSDK.shared.setup(config)
    }

    private func configureRevenueCat() {
        Purchases.logLevel = Config.isDevelopment ? .debug : .error
        Purchases.configure(withAPIKey: Config.revenueCatApiKey)
    }
}
