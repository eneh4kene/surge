import Foundation

enum Config {
    // MARK: - Supabase
    static let supabaseUrl   = ProcessInfo.processInfo.environment["SUPABASE_URL"]   ?? ""
    static let supabaseAnonKey = ProcessInfo.processInfo.environment["SUPABASE_ANON_KEY"] ?? ""

    // MARK: - PostHog
    static let postHogApiKey = ProcessInfo.processInfo.environment["POSTHOG_API_KEY"] ?? ""

    // MARK: - RevenueCat
    static let revenueCatApiKey = ProcessInfo.processInfo.environment["REVENUECAT_IOS_KEY"] ?? ""

    // MARK: - Sentry
    static let sentryDsn = ProcessInfo.processInfo.environment["SENTRY_DSN"] ?? ""

    // MARK: - Jamendo
    static let jamendoClientId = ProcessInfo.processInfo.environment["JAMENDO_CLIENT_ID"] ?? ""

    // MARK: - Environment
    static var isDevelopment: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    static var environment: String {
        isDevelopment ? "development" : "production"
    }
}
