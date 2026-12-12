import Device
import Domain
import Application
import Foundation

// Configuration (stays in the app: it reads Bundle.main and the build environment)
public struct BrokerConfig {
    /// Points at the broker running locally on the Mac when built for
    /// the Simulator in Debug (the Simulator shares the Mac's network,
    /// so localhost reaches `go run .` directly) — lets new broker
    /// endpoints be tested end-to-end without a production deploy
    /// first. A real device (even in Debug) and any Release build
    /// always use the deployed production URL.
public     static let baseURL: String = {
        #if targetEnvironment(simulator) && DEBUG
        if let override = ProcessInfo.processInfo.environment["BROKER_BASE_URL_OVERRIDE"], !override.isEmpty {
            return override
        }
        return "http://127.0.0.1:8080"
        #else
        return "https://london-commuter-broker-886436032817.europe-west2.run.app"
        #endif
    }()
public     static let apiKeyHeaderName = "X-API-Key"

    // Load API key, preferring the value baked into Info.plist at build
    // time (BrokerAPIKey -> $(BROKER_API_KEY), injected via an xcodebuild
    // command-line build-setting override — see docs/DEPLOY.md). This is
    // what's actually used for every real install (Xcode Run, TestFlight,
    // or `devicectl install`): none of those give the process an
    // environment variable the way Xcode's own debugger launch does.
    // The env var is kept as a convenience override for local dev (e.g.
    // running the app in the Simulator from the command line without a
    // full archive build).
public     static var apiKey: String {
        key(environment: ProcessInfo.processInfo.environment, info: { Bundle.main.object(forInfoDictionaryKey: $0) })
    }

    /// The rule above over a given environment and Info.plist (the seam for `AppDeviceTests`).
    static func key(environment: [String: String], info: (String) -> Any?) -> String {
        if let key = environment["BROKER_API_KEY"], !key.isEmpty {
            return key
        }
        if let key = info("BrokerAPIKey") as? String,
           !key.isEmpty, key != "$(BROKER_API_KEY)" {
            return key
        }
        return "configure_api_key_here"
    }
}
