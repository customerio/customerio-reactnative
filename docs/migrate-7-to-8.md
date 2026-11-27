# Migrating from 7.x to 8.0

Version 8.0 changes how the SDK installs on iOS. Android and the JavaScript API are unchanged.

## What changed

- **iOS installs through React Native's Swift Package Manager (SwiftPM) mode only.** SwiftPM mode
  (`npx react-native spm`) builds the app's native libraries as Swift packages instead of CocoaPods
  pods. It ships with React Native 0.87 as a preview, keeps its settings in `package.json` from 0.88,
  and is planned to become React Native's default in 0.89.
- **CocoaPods is no longer supported.** CocoaPods' central repository (trunk) stops accepting new
  versions on December 2, 2026, so new versions of the native Customer.io iOS SDK (customerio-ios)
  can't be published there. Running `pod install` with 8.0 stops with a message that points here.
- **Subspecs are gone.** The optional iOS modules are switched on in `android/gradle.properties`, the
  file the Android build already reads, and both push providers are always available.
- **The rich push podspec is gone.** The Notification Service Extension gets customerio-ios as a Swift
  package in Xcode.

If your app can't move to SwiftPM mode yet, stay on 7.x. 7.4.0 ships customerio-ios 5.3.1, the last
version on CocoaPods trunk.

## Before you start

- **React Native 0.88 or later** with the New Architecture.
- **Every native library in the app must work in SwiftPM mode.** React Native builds the whole app one
  way or the other. A library works when it ships a `Package.swift`, provides a SwiftPM autolinking
  plugin, or can be converted with `npx react-native spm scaffold`. Check before you start: if one of
  your libraries can't be built, stay on 7.x until it can.
- **Expo apps** keep customerio-reactnative 7.x until a customerio-expo-plugin release supports
  Expo's SwiftPM preview (`experiments.swiftPackageManager`, Expo SDK 58+).
- **Apps using React Native Firebase** keep 7.x for now. React Native Firebase (27.2) ships no
  `Package.swift` and mixes Swift with Objective-C, so React Native's SwiftPM mode can't build it.

## 1. Update the package

```bash
npm install customerio-reactnative@^8
```

## 2. Move your subspecs to gradle.properties

In 7.x you picked iOS features with Podfile subspecs. In 8.0 the SDK's SwiftPM plugin reads these keys
from `android/gradle.properties` next to your app's `package.json`, the same keys the Android build
uses:

| 7.x Podfile subspec | 8.0 |
|---|---|
| `nopush`, `apn`, `fcm`, `fcm-core` | Nothing. MessagingPushAPN and MessagingPushFCM are both linked; your AppDelegate picks one, as before. FCM apps add Firebase themselves (step 5). |
| `location` | `customerio_location_enabled=true` |
| `geofence` | `customerio_geofence_enabled=true` (turns on location as well) |
| `liveactivities` | `customerio_live_activities_enabled=true` |

```properties
# android/gradle.properties
customerio_location_enabled=true
customerio_geofence_enabled=true
customerio_live_activities_enabled=true
```

The modules are off by default. Values follow Gradle's rules: `true`, `y` and `1` turn a module on.
A module that is off is still callable from JavaScript, as in 7.x without the subspec: location and
geofence calls do nothing, without an error or a warning; the live activity `start`, `update` and `end`
calls reject with `live_activity_module_unavailable`, and `handleWidgetUrl` returns the URL unchanged.

## 3. Convert the app to SwiftPM mode

From your app's directory:

```bash
npx react-native spm add --deintegrate
```

This removes CocoaPods from the Xcode project, strips React Native from the Podfile and adds React
Native's Swift packages, including this SDK, to your app target. Commit the changes to the Xcode
project. If your project has more than one app target, name yours:

```bash
node node_modules/react-native/scripts/setup-apple-spm.js add --deintegrate --product-name YourApp
```

On React Native 0.89:

- `npx react-native spm` comes from `@react-native/community-cli-plugin`. The 0.89 template lists it in
  `devDependencies`; add it at your React Native version if your app doesn't.
- If your app target's build configurations are based on your own `.xcconfig` files, React Native asks
  you to `#include` its generated `ios/ReactNativeSPM/ReactNativeSPM.xcconfig` from them and prints the
  exact line. `#include?` also works on 0.88, where the file doesn't exist.

Then:

- **On React Native 0.88, keep an `ios/Podfile` as a placeholder.** React Native's CLI finds the iOS
  project through it. The version `spm add` leaves isn't valid Ruby, so replace its contents with a
  comment saying the app uses SwiftPM mode. (On 0.89, `spm add` leaves the Podfile as it was.)
  CocoaPods doesn't run anymore.
- **Remove the Customer.io pod lines** (`customerio-reactnative`, `customerio-reactnative-richpush`,
  `CustomerIOLiveActivities*`) and any `post_install` code you added for this SDK.
- **Delete `ios/YourApp.xcworkspace`** if CocoaPods created one. `spm add --deintegrate` leaves it,
  and `npx react-native run-ios` picks a workspace over the project. Build `ios/YourApp.xcodeproj`.
- **Exclude `ios/build` from TypeScript and ESLint.** SwiftPM mode links native library sources into
  `ios/build/generated`, and tools that walk the app would check them. For example, in
  `tsconfig.json`: `"exclude": ["**/node_modules", "ios/build"]`.

Your Customer.io Swift code doesn't change: `import customerio_reactnative`,
`import CioMessagingPushAPN` or `import CioMessagingPushFCM` work as before. FCM apps import
`FirebaseCore` and `FirebaseMessaging` from Firebase's Swift package, as the example app does.

## 4. Add customerio-ios to your app extensions

React Native's packages reach your app target only, so app extensions add customerio-ios themselves.
In Xcode, open **File > Add Package Dependencies**, enter
`https://github.com/customerio/customerio-ios.git`, and choose **Up to Next Major Version** from the version in
`node_modules/customerio-reactnative/package.json` (`cioNativeiOSSdkVersion`, for example `5.3.1`).
The SDK pins that exact version, and SwiftPM resolves your range to it.

- **Notification Service Extension** (rich push): add **MessagingPushAPN** or **MessagingPushFCM** to
  the extension target. This replaces the `customerio-reactnative-richpush` pod.
- **Live Activity widget**: add **LiveActivities_Attributes** and **LiveActivities_Templates** to the
  widget target. This replaces the `CustomerIOLiveActivitiesAttributes` and
  `CustomerIOLiveActivitiesTemplates` pods.

The extension code doesn't change.

## 5. Firebase (FCM apps only)

The SDK links Customer.io's Firebase adapter, which finds FirebaseMessaging at runtime and brings no
Firebase of its own. APN apps get no Firebase.

Add `https://github.com/firebase/firebase-ios-sdk` in **File > Add Package Dependencies** and add
**FirebaseMessaging** to your app target. (Apps that get Firebase from React Native Firebase stay on
7.x for now; see "Before you start".)

Without FirebaseMessaging in the app, `MessagingPushFCM.initialize` stops the app at launch, as in 7.x.

## 6. Build

```bash
npx react-native run-ios
```

After you change a module switch in `gradle.properties`, run `npx react-native spm update` before
building, or build twice. React Native re-syncs from an Xcode build phase when an existing
`gradle.properties` changes, but Xcode resolves packages before that phase runs: the first build still
compiles the old modules and reports "its Swift package changed during this build", and the second
build uses the new ones. React Native 0.88 doesn't notice a `gradle.properties` created after the last
sync at all, so run `spm update` in that case.

### CI

- Replace `pod install` with `npx react-native spm update` after `npm ci`.
- Build with `-project ios/YourApp.xcodeproj` instead of `-workspace`.
- Optionally cache `~/Library/Caches/ReactNative/spm-artifacts`, where React Native downloads its
  prebuilt frameworks.

## Troubleshooting

- **`pod install` reports "customerio-reactnative 8.x supports only React Native's Swift Package
  Manager mode"**: the app still installs through CocoaPods. Follow step 3, or stay on 7.x.
- **"Package.swift is missing for library …"**: another library doesn't support SwiftPM mode. Run
  `npx react-native spm scaffold` and keep the result with `npx patch-package <library>`, ask the
  library's maintainer to ship a `Package.swift`, or stay on 7.x.
- **Location or geofence calls do nothing on iOS**: set the switch from step 2, run
  `npx react-native spm update` and rebuild.
- **`NativeLiveActivities` can't be found when compiling the AppDelegate or SceneDelegate**: set
  `customerio_live_activities_enabled=true`.
- **Undefined symbols for `CioLocationGeofence` or `CioLocation` after turning a module off**: code
  guarded by `#if canImport(...)` can still see the module an earlier build left in DerivedData.
  Clean the build folder (**Product > Clean Build Folder**) once.
