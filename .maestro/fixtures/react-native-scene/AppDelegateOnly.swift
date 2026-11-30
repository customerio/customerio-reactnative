import CioMessagingPushAPN
import React
import ReactAppDependencyProvider
import React_RCTAppDelegate
import UIKit

// The AppDelegate-only host: React Native's 0.84 template AppDelegate with Customer.io's push wrapper and
// React Native's Linking entry points, as React Native's Linking guide has apps add them. Without a scene
// lifecycle the SDK hands a tapped push's link to these methods.
@main
class AppDelegateWithCioIntegration: CioAppDelegateWrapper<AppDelegate> {}

class AppDelegate: UIResponder, UIApplicationDelegate {
    private static let launchModeKey = "CioSceneE2EMode"
    private static let persistedModeKey = "CioSceneE2EPersistedMode"

    var window: UIWindow?
    var reactNativeDelegate: ReactNativeDelegate?
    var reactNativeFactory: RCTReactNativeFactory?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // App.tsx reads the routing mode the prepare flow passes as a launch argument; the scene host's
        // SceneDelegate persists it the same way.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains(Self.launchModeKey) || arguments.contains("-\(Self.launchModeKey)"),
           let mode = UserDefaults.standard.string(forKey: Self.launchModeKey)
        {
            UserDefaults.standard.set(mode, forKey: Self.persistedModeKey)
        }

        MessagingPushAPN.initialize(
            withConfig: MessagingPushConfigBuilder().build()
        )

        let delegate = ReactNativeDelegate()
        let factory = RCTReactNativeFactory(delegate: delegate)
        delegate.dependencyProvider = RCTAppDependencyProvider()
        reactNativeDelegate = delegate
        reactNativeFactory = factory

        window = UIWindow(frame: UIScreen.main.bounds)
        factory.startReactNative(
            withModuleName: "CioRnSceneHost",
            in: window,
            launchOptions: launchOptions
        )
        return true
    }

    func application(
        _ app: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        RCTLinkingManager.application(app, open: url, options: options)
    }

    func application(
        _ application: UIApplication,
        continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void
    ) -> Bool {
        RCTLinkingManager.application(application, continue: userActivity, restorationHandler: restorationHandler)
    }
}

class ReactNativeDelegate: RCTDefaultReactNativeFactoryDelegate {
    override func sourceURL(for bridge: RCTBridge) -> URL? {
        bundleURL()
    }

    override func bundleURL() -> URL? {
        Bundle.main.url(forResource: "main", withExtension: "jsbundle")
    }
}
