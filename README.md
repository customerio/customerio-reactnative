<p align="center">
  <a href="https://customer.io">
    <img src="https://avatars.githubusercontent.com/u/1152079?s=200&v=4" height="60">
  </a>
</p>

[![npm version](https://img.shields.io/npm/v/customerio-reactnative.svg)](https://www.npmjs.com/package/customerio-reactnative)
[![npm downloads](https://img.shields.io/npm/dm/customerio-reactnative)](https://www.npmjs.com/package/customerio-reactnative)
![min React Native version is 0.77 on Android and 0.79 on iOS](https://img.shields.io/badge/min%20React%20Native-0.77%20Android%20%7C%200.79%20iOS-purple)
![min Android SDK version is 24](https://img.shields.io/badge/min%20Android%20SDK-24-green)
![min iOS version is 15.1](https://img.shields.io/badge/min%20iOS%20version-15.1-blue)
[![Contributor Covenant](https://img.shields.io/badge/Contributor%20Covenant-2.0-4baaaa.svg)](CODE_OF_CONDUCT.md)

# Customer.io React Native SDK

The official Customer.io SDK for React Native enables you to integrate mobile messaging features—like in-app messaging and push notifications—into your app. These features can be triggered by events sent through the SDK and configured using your Customer.io campaigns.

> 📖 Full documentation: [customer.io/docs/sdk/react-native](https://customer.io/docs/sdk/react-native/)  
> 🧪 Example apps: [see the `/example` directory](/example)

---

## Requirements

| | Minimum | Where it comes from |
|---|---|---|
| React Native | 0.77 on Android; on iOS 0.79 with CocoaPods, 0.88 in React Native's Swift Package Manager mode; New Architecture enabled | On iOS the SDK gets customerio-ios from its Swift package (since 8.0.0), through CocoaPods or React Native's Swift Package Manager mode, whose settings React Native reads from `package.json` starting with 0.88. On CocoaPods, React Native before 0.79 doesn't register the SDK's TurboModules (7.x neither). The SDK supports only the New Architecture (since 6.0.0). Its Android module applies the Compose compiler plugin with your app's Kotlin version, which needs Kotlin 2.0 or later; React Native 0.77 is the first release whose template uses Kotlin 2.0. |
| iOS | 15.1 | React Native 0.76 and later require iOS 15.1. |
| Android | API 24 (Android 7.0) | React Native 0.76 and later require API 24. |
| Android build | `compileSdkVersion` 36, Android Gradle Plugin 8.9.1 | The native Android SDK depends on AndroidX Core 1.17, which requires both. |

The native Customer.io SDKs (5.0.0) require iOS 15 and API 24, which these React Native minimums
already cover.

Apps created from the React Native 0.81 template or later meet the Android build requirement as
generated. CI builds Android template apps with React Native 0.81 and 0.88; iOS template apps with
React Native 0.79, 0.88 and 0.89 on CocoaPods (without `use_frameworks!`, and with static and
dynamic frameworks) and with 0.88 and 0.89 in Swift Package Manager mode; and the example app and the
scene E2E host in Swift Package Manager mode. On React Native 0.77 to 0.80, update the app's Android build:

- Set `compileSdkVersion = 36` and `buildToolsVersion = "36.0.0"` in `android/build.gradle`.
- On 0.77 to 0.79, also raise the Android Gradle Plugin to 8.9.1 or later
  (`classpath("com.android.tools.build:gradle:8.9.1")`), which needs Gradle 8.11.1 or later in
  `android/gradle/wrapper/gradle-wrapper.properties`.

Expo apps use customerio-expo-plugin 5.0, the plugin release that works with customerio-reactnative 8.0. Coming
from plugin 4.x, follow its
[migration guide](https://github.com/customerio/customerio-expo-plugin/blob/main/docs/migrate-4-to-5.md).

---

## Installation

```bash
npm install customerio-reactnative
```

### iOS

From 8.0, the SDK gets the native Customer.io iOS SDK (customerio-ios) from its Swift package, whichever
way your app builds its native libraries; no Customer.io pod is installed. Coming from 7.x, follow the
[migration guide](docs/migrate-7-to-8.md).

#### CocoaPods

Apps that install their pods with CocoaPods keep doing so. `pod install` adds customerio-ios to the SDK's
pod as a Swift package, with or without `use_frameworks!` (static or dynamic).

1. Choose the push provider and optional modules with the subspecs, as in 7.x:

   ```ruby
   # ios/Podfile, in the app target, before `use_native_modules!`
   pod 'customerio-reactnative/apn', :path => '../node_modules/customerio-reactnative'
   pod 'customerio-reactnative/location', :path => '../node_modules/customerio-reactnative'
   ```

   | Subspec | Links |
   |---|---|
   | none, or `nopush` | MessagingPush, with no push provider |
   | `apn` | MessagingPushAPN |
   | `fcm-core` | MessagingPushFCM, with FirebaseMessaging from your app (step 5) |
   | `fcm` | MessagingPushFCM, and the FirebaseMessaging pod (8.7 up to, not including, 14), as in 7.x. FirebaseMessaging's last pod is 12.19.0, so this stays on Firebase 12 |
   | `location`, `geofence`, `liveactivities` | that module (geofence turns on location as well) |

   APN and FCM can't be combined. Or set the same choices as globals at the top of `ios/Podfile`, before any
   target; the subspecs add to them:

   ```ruby
   $customerio_push_provider = 'apn' # or 'fcm-core', 'fcm'
   $customerio_location_enabled = true
   $customerio_geofence_enabled = true
   $customerio_live_activities_enabled = true
   ```

   On CocoaPods, iOS ignores `android/gradle.properties`, as in 7.x: its location and geofence keys turn those
   modules on for Android only.

2. Install, and again after changing one:

   ```bash
   cd ios && pod install
   ```

3. Rich push: add the rich push pod to your Notification Service Extension target. It links customerio-ios's
   push product from its Swift package and compiles none of the React Native bridge:

   ```ruby
   target 'NotificationService' do
     pod 'customerio-reactnative-richpush/apn', :path => '../node_modules/customerio-reactnative' # or /fcm
   end
   ```

4. Live Activities: add `https://github.com/customerio/customerio-ios.git` to the project in Xcode
   (**File > Add Package Dependencies**, **Up to Next Major Version** from the major version of the
   `cioNativeiOSSdkVersion` in the SDK's `package.json`, for example `5.0.0`), and add
   **LiveActivities_Attributes** and **LiveActivities_Templates** to the widget target. The SDK pins an exact
   version and Swift Package Manager resolves your range to it, so SDK updates don't need this changed.

5. FCM apps use `fcm-core` and add FirebaseMessaging from Firebase's Swift package to the app target: in Xcode,
   **File > Add Package Dependencies**, `https://github.com/firebase/firebase-ios-sdk.git`, **Up to Next Major
   Version** from `13.0.0`, with **FirebaseMessaging** on the app target, then `pod install`. Firebase's package
   needs Xcode 26.2 or later, and works without `use_frameworks!` or the deployment-target helper. If other pods
   in your app bring Firebase or Google's libraries (Google Sign-In, ML Kit), or your app uses React Native
   Firebase, check [Moving iOS FCM to Firebase 13](docs/move-fcm-to-firebase-13.md) first; it also covers apps
   already on `fcm`.

   Apps already on the `fcm` subspec need no change. It keeps installing Firebase as pods, as in 7.x, shared with
   the app's other Firebase pods, and stays on Firebase 12 (FirebaseMessaging's last pod is 12.19.0). `pod install`
   prints a note that links the guide above. Firebase's pods need `use_frameworks!` and, with Xcode 27, the
   [deployment-target helper](docs/cocoapods-deployment-target-normalization.md).

On React Native before 0.84, React Native builds its `fmt` dependency from source, and Xcode 27.2 rejects
it with a `consteval` error, with or without this SDK. Build `fmt` as C++17 in your Podfile's `post_install`,
after `react_native_post_install`:

```ruby
installer.pods_project.targets.each do |target|
  next unless target.name == 'fmt'
  target.build_configurations.each { |config| config.build_settings['CLANG_CXX_LANGUAGE_STANDARD'] = 'c++17' }
end
```

If `bundle exec pod install` fails with `cannot load such file -- kconv` on Ruby 3.4 or later, with or without
this SDK, add `gem 'nkf'` to your Gemfile and run `bundle install`: older React Native templates (such as 0.79's)
don't list it. If Xcode rejects other pods' deployment targets, see the
[deployment-target guide](docs/cocoapods-deployment-target-normalization.md).

#### React Native's Swift Package Manager mode (React Native 0.88+)

Every native library in the app has to support this mode.

1. Apps still on CocoaPods convert once, then commit the changes to the Xcode project. On React
   Native 0.88, keep an `ios/Podfile` (React Native's CLI finds the iOS project through it) with only a
   comment in it, since the one this command leaves isn't valid Ruby. Delete any CocoaPods
   `ios/YourApp.xcworkspace`.

   ```bash
   npx react-native spm add --deintegrate
   ```

   Apps already in Swift Package Manager mode run `npx react-native spm update` after installing.

2. Choose the push provider and turn on the optional modules you use in `android/gradle.properties`. The
   Android build reads the location and geofence keys too; the push provider and live activities are
   iOS-only. By default there's no push provider (the SDK links MessagingPush on its own) and every module
   is off; geofence turns on location as well.

   ```properties
   # apn, or fcm (MessagingPushFCM, with FirebaseMessaging from your app)
   customerio_push_provider=apn
   customerio_location_enabled=true
   customerio_geofence_enabled=true
   customerio_live_activities_enabled=true
   ```

   After changing one, run `npx react-native spm update` before building. Without it, that build stops
   with "its Swift package changed during this build ... Build again", and the next build uses the new
   modules.

3. For rich push and Live Activities, add `https://github.com/customerio/customerio-ios.git` to the
   project in Xcode (**File > Add Package Dependencies**, Up to Next Major Version from the major version of
   the `cioNativeiOSSdkVersion` in the SDK's `package.json`, for example `5.0.0`). Add **MessagingPushAPN** or
   **MessagingPushFCM** to the Notification Service Extension target, and **LiveActivities_Attributes**
   and **LiveActivities_Templates** to the widget target.

4. FCM apps add FirebaseMessaging from `https://github.com/firebase/firebase-ios-sdk` to the app target.
   React Native Firebase doesn't build in this mode; apps using it install with CocoaPods.

#### Both

Only the push provider you choose is linked, as with 7.x's subspecs; APN apps get no Firebase.

---

## SDK Initialization

Here’s a simplified example showing how to initialize the SDK to enable most mobile features:

```ts
import {
  CustomerIO,
  CioConfig,
  CioLogLevel,
  CioRegion,
} from 'customerio-reactnative';

useEffect(() => {
  const config: CioConfig = {
    cdpApiKey: 'your-cdp-api-key', // Required
    migrationSiteId: 'your-site-id', // Optional, for migrating from older SDKs
    region: CioRegion.US, // Or CioRegion.EU
    logLevel: CioLogLevel.Debug,
    trackApplicationLifecycleEvents: true,
    inApp: {
      siteId: 'your-site-id', // Optional with a pk_ key
    },
    push: {
      android: {
        pushClickBehavior: 'ActivityPreventRestart', // Optional
      },
    },
  };

  CustomerIO.initialize(config);
}, []);
```

> 🔑 For help finding your credentials, check out the [Quick Start Guide](https://customer.io/docs/sdk/react-native/quick-start-guide/#step-1).

---

## 📲 Push Notifications

This SDK supports [rich push notifications](https://customer.io/docs/sdk/react-native/rich-push/) using Firebase (for Android) and either Firebase or APNs (for iOS). Follow our [push setup guide](https://customer.io/docs/sdk/react-native/push/) to configure your project for push. On iOS, use the packages from [iOS installation](#ios) in place of the guide's CocoaPods steps.

On iOS, a React Native 0.88+ `UIScene` host using the acknowledged handler must declare that ownership before React Native starts. This API is not used on Android or by AppDelegate-only hosts. Call this first in `scene(_:willConnectTo:options:)` so cold destinations wait for the JavaScript handler instead of entering the legacy `Linking` path:

```swift
NativeCustomerIO.configureAcknowledgedSceneDeepLinkRouting()
```

Register the app's Customer.io deep-link handler before calling `CustomerIO.initialize`. Return
`true` after routing a URL. Return `false` to let the native SDK try the host AppDelegate, then pass
a host-owned custom scheme to React Native `Linking` or open other URLs through the system. If your
handler might decline an app-owned custom scheme, keep a `Linking` URL listener registered for that
fallback. A thrown error, rejected promise, missing handler, or handler timeout follows the same
native fallback. Cold URLs wait up to ten seconds for registration and are replayed once the handler
is ready. After delivery, the handler has ten seconds to settle. If it takes longer, native fallback
runs; a handler that later routes the URL can cause a second navigation because its acknowledgement
cannot cancel the fallback.

```typescript
const subscription = CustomerIO.setDeepLinkHandler(async (url) => {
  if (!canRouteInApp(url)) {
    return false;
  }

  await routeInApp(url);
  return true;
});

CustomerIO.initialize(config);
```

Remove the returned subscription when the routing owner is torn down. If no replacement handler
registers, later destinations wait for the readiness timeout and then use the native fallback.

The existing `Linking` path remains available for backward compatibility. Keep
`NativeCustomerIO.configureSceneDeepLinkRouting()` in your SceneDelegate, then signal readiness
after registering the listener:

```typescript
const subscription = Linking.addEventListener('url', ({ url }) => {
  // Route the URL in your app.
});
CustomerIO.setDeepLinkRoutingReady();
```

Cold destinations wait up to ten seconds for this readiness signal. If it does not arrive, the SDK
tries the host AppDelegate, passes a host-owned custom scheme to React Native `Linking`, or opens
other URLs through the system.

This older path cannot acknowledge whether JavaScript handled the URL, so the SDK cannot safely fall back after it publishes a `Linking` event. Prefer `setDeepLinkHandler` for new UIScene integrations. Older React Native versions and AppDelegate-only hosts keep their existing deep-link integration.

Expo apps keep the `Linking` path. With config-plugin auto-initialization, register the app's
`Linking` listener, then call `CustomerIO.setDeepLinkRoutingReady()` after the router is ready. The
Expo plugin configures its native scene lifecycle automatically, so Expo app code does not call a
native configuration method. Apps using JavaScript initialization register the router before
`CustomerIO.initialize`; initialization marks Linking ready automatically.

This integration applies after the host has adopted React Native's UIScene lifecycle; the plugin does not replace React Native's root application lifecycle.

This release's compatibility scope is one simultaneous window scene. Multiple simultaneous React Native window scenes are not supported. React Native's URL notification is process-wide, so SDK-published destinations may reach every connected React Native instance rather than one selected window.

### Push carousels

A push carousel is one notification with several cards, each with its own image and link. Android needs nothing beyond
the SDK; iOS needs a Notification Content Extension with customerio-ios's MessagingPushCarousel product. See
[docs/push-carousels.md](docs/push-carousels.md).

### iOS FCM

With FCM chosen, the SDK links MessagingPushFCM and Customer.io's Firebase adapter, which finds
FirebaseMessaging at runtime. Without FirebaseMessaging in the app, `MessagingPushFCM.initialize` stops the
app at launch. Your app adds FirebaseMessaging from `https://github.com/firebase/firebase-ios-sdk` to the app
target: on CocoaPods with the `fcm-core` subspec, and in Swift Package Manager mode. On CocoaPods, the `fcm`
subspec adds the FirebaseMessaging pod instead, as in 7.x, which stays on Firebase 12, the last on CocoaPods. Apps on
`fcm` need no change; to move to Firebase 13, see [Moving iOS FCM to Firebase 13](docs/move-fcm-to-firebase-13.md).

Apps with React Native Firebase install with CocoaPods and use the `fcm-core` subspec, as in 7.x: React Native
Firebase supplies FirebaseMessaging. Its default (Firebase from Swift packages) needs React Native Firebase 26.3.3 or
later and `use_frameworks! :linkage => :dynamic`; with `$RNFirebaseDisableSPM = true` (Firebase from pods, React
Native Firebase 26 only: 27 stops `pod install` with it), use static frameworks. Tested with React Native Firebase
26.4.2 (both) and 27.2.0 (its default); the
[migration guide](docs/migrate-7-to-8.md#a4-react-native-firebase) has the AppDelegate details.

---

## 🔴 Live Activities

Enable the activity types you use under the `liveNotifications` key of your SDK config. On iOS, also add `NSSupportsLiveActivities` to your app's `Info.plist`, turn the module on (the `liveactivities` subspec or `$customerio_live_activities_enabled = true` in the Podfile on CocoaPods, `customerio_live_activities_enabled=true` in `android/gradle.properties` in Swift Package Manager mode), and add a Widget Extension that renders the SDK's built-in templates (see [iOS installation](#ios)). Without the `Info.plist` key, iOS refuses to start any activity:

```xml
<key>NSSupportsLiveActivities</key>
<true/>
```

**One manual step is required on iOS.** Forward every opened URL to the SDK from the host's active lifecycle, or taps on a Live Activity are not attributed. `NativeLiveActivities` comes from the SDK's Swift module, so import it. This only compiles once the module is on: on CocoaPods, the `liveactivities` subspec or `$customerio_live_activities_enabled = true` in the Podfile; in Swift Package Manager mode, `customerio_live_activities_enabled=true` in `android/gradle.properties`.

For an AppDelegate host:

```swift
import customerio_reactnative
import React

extension AppDelegate {
  func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
    // Reports an `opened` metric and returns the deep link to route to. A non-Customer.io URL comes
    // back unchanged; `nil` means the activity carried no deep link, so there is nothing to open.
    guard let routableUrl = NativeLiveActivities.handleWidgetUrl(url) else { return true }
    return RCTLinkingManager.application(app, open: routableUrl, options: options)
  }
}
```

A React Native `AppDelegate` conforms to `UIApplicationDelegate` directly rather than subclassing, so this method is not an `override`, and the URL is passed on to `RCTLinkingManager` instead of `super`. See [the sample app's `AppDelegate.swift`](/example/ios/SampleApp/AppDelegate.swift) for this in context.

For a `UIScene` host, handle both lifecycle paths. At scene connection, pass the connection options through the wrapper so a cold Live Activity tap is attributed and its destination enters the acknowledged Customer.io router. Ordinary app links remain in React Native launch options for `Linking`:

```swift
import customerio_reactnative

reactNativeFactory?.startReactNative(
  withModuleName: "YourApp",
  in: window,
  launchOptions: NativeLiveActivities.reactNativeLaunchOptions(from: connectionOptions)
)
```

Then replace the ordinary React Native URL-forwarding body in the existing `SceneDelegate` for warm opens. This reports Live Activity taps, sends Customer.io destinations through the configured Customer.io router, and forwards ordinary app links to React Native `Linking`:

```swift
import customerio_reactnative

func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
  for context in URLContexts {
    NativeLiveActivities.handleAndRouteWidgetUrl(context.url)
  }
}
```

Do not also pass those URLs to `RCTLinkingManager`. The helper already routes them through the
Customer.io bridge, and forwarding them again can deliver the same URL twice.

Android needs no equivalent native step.

For Expo Router, unwrap the URL once in the app's top-level `app/+native-intent.tsx` file:

```typescript
import { CustomerIO } from 'customerio-reactnative';

export async function redirectSystemPath({ path }: { path: string }) {
  return CustomerIO.liveActivities.handleWidgetUrl(path);
}
```

This reports the opened event, returns the customer's destination, preserves ordinary URLs, and
returns `null` for a Customer.io tracking URL without a destination. Do not also call the helper
from a `Linking` listener because processing the same tracking URL twice reports two opened events.
Expo apps without Expo Router can apply the helper once in their central `Linking` initial-URL and
subscription pipeline.

---

## Identify Users, Track Events, and More

Customer.io helps you personalize your mobile experience:

- 👤 [Identify users](https://customer.io/docs/sdk/react-native/identify/) to associate events and devices with profiles
- 📊 [Track events](https://customer.io/docs/sdk/react-native/track-events/) to trigger messaging based on user behavior
- 💬 [In-App Messages](https://customer.io/docs/sdk/react-native/in-app/) are server-driven and blend seamlessly with your app

---

## Contributing

We welcome contributions! To get started:

1. Review our [example app](/example) to help with local development.
2. Follow our [Code of Conduct](CODE_OF_CONDUCT.md).

---

## License

[MIT](LICENSE)
