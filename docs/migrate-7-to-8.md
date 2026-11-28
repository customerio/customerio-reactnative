# Migrating from 7.x to 8.0

Version 8.0 changes how the native Customer.io iOS SDK (customerio-ios) reaches your app. Android and the
JavaScript API are unchanged.

## What changed

- **customerio-ios comes from its Swift package, never from a CocoaPods pod.** CocoaPods' central
  repository (trunk) stops accepting new versions on December 2, 2026, so new customerio-ios versions
  can't be published there. 7.4.0 ships customerio-ios 5.3.1, the last version on trunk.
- **Your app can keep CocoaPods.** `pod install` adds customerio-ios to the SDK's pod as a Swift package,
  through React Native's `spm_dependency`. Or move to React Native's Swift Package Manager mode
  (`npx react-native spm`), which builds every native library as a Swift package.
- **No Customer.io pod is installed.** Podfile lines for customerio-ios's own pods (`CustomerIO*`,
  `CioFirebaseWrapper`, `CustomerIOLiveActivities*`) stop `pod install` with a message saying what replaces
  them.
- **Subspecs become switches.** The optional iOS modules (location, geofence, live activities) are
  switched on with Podfile globals or `android/gradle.properties`, and both push providers are always
  available. On CocoaPods, the 7.x subspecs still work and print a deprecation note.

## Before you start

- **React Native with the New Architecture:** 0.79 or later on CocoaPods, 0.88 or later in Swift
  Package Manager mode. On CocoaPods, React Native before 0.79 doesn't register the SDK's
  TurboModules; 7.x fails the same way there.
- **Expo apps** keep customerio-reactnative 7.x until the customerio-expo-plugin release that supports 8.0.
- **Apps using React Native Firebase** keep CocoaPods (A); see A4. React Native Firebase ships no
  `Package.swift`, so it doesn't build in React Native's Swift Package Manager mode.

## 1. Update the package

```bash
npm install customerio-reactnative@^8
```

Then follow **A** to keep CocoaPods, or **B** to move to Swift Package Manager mode.

## A. Keep CocoaPods

### A1. Move your subspecs to Podfile globals

7.x Podfiles keep installing: each subspec still does what it did and prints a deprecation note. To
silence the notes, set the switches at the top of `ios/Podfile`, before any target, and drop the
subspecs:

| 7.x Podfile | 8.0 |
|---|---|
| `pod 'customerio-reactnative/apn'`, `/nopush`, `/fcm-core` | Nothing (autolinking adds the pod). MessagingPushAPN and MessagingPushFCM are both linked; your AppDelegate picks one, as before. |
| `pod 'customerio-reactnative/fcm'` | Unchanged: it adds FirebaseMessaging, now from firebase-ios-sdk's Swift package (8.7 up to, not including, 14, as in 7.x). Leave it out if your app already has FirebaseMessaging, such as from React Native Firebase (A4). |
| `location` subspec | `$customerio_location_enabled = true` |
| `geofence` subspec | `$customerio_geofence_enabled = true` (turns on location as well) |
| `liveactivities` subspec | `$customerio_live_activities_enabled = true` |

```ruby
# ios/Podfile, at the top
$customerio_location_enabled = true
$customerio_geofence_enabled = true
$customerio_live_activities_enabled = true
```

The modules are off by default. Without any of these globals, the SDK reads the same switches from
`android/gradle.properties` (see B2). Run `pod install` after changing a switch. A module that is off is
still callable from JavaScript, as in 7.x without the subspec: location and geofence calls do nothing,
without an error or a warning; the live activity `start`, `update` and `end` calls reject with
`live_activity_module_unavailable`, and `handleWidgetUrl` returns the URL unchanged.

### A2. Extensions

- **Notification Service Extension** (rich push): keep `pod 'customerio-reactnative-richpush/apn'` (or
  `/fcm`). It now links customerio-ios's MessagingPushAPN or MessagingPushFCM product from its Swift
  package instead of a pod. The extension code doesn't change.
- **Live Activity widget**: remove `pod 'CustomerIOLiveActivitiesAttributes'` and
  `pod 'CustomerIOLiveActivitiesTemplates'`. In Xcode, open **File > Add Package Dependencies**, enter
  `https://github.com/customerio/customerio-ios.git`, choose **Up to Next Major Version** from the major
  version of the `cioNativeiOSSdkVersion` in `node_modules/customerio-reactnative/package.json` (for example
  `5.0.0`), and add **LiveActivities_Attributes** and **LiveActivities_Templates** to the widget target.
  Both resolve in your workspace as one package: the SDK pins an exact version and your range resolves to
  it, so SDK updates within the major version don't need this changed (an exact version here would conflict
  with the next SDK update).

### A3. Install and build

```bash
cd ios && pod install
```

It works without `use_frameworks!` and with static or dynamic frameworks. Keep building the
`.xcworkspace`. If your Podfile requires the 7.x deployment-target helper
(`ios/cocoapods_deployment_target.rb`), it keeps working; see the
[deployment-target guide](cocoapods-deployment-target-normalization.md).

On React Native before 0.84, React Native builds its `fmt` dependency from source, and Xcode 27.2 rejects
it with a `consteval` error, with or without this SDK. Build `fmt` as C++17 in your Podfile's
`post_install`, after `react_native_post_install`:

```ruby
installer.pods_project.targets.each do |target|
  next unless target.name == 'fmt'
  target.build_configurations.each { |config| config.build_settings['CLANG_CXX_LANGUAGE_STANDARD'] = 'c++17' }
end
```

Your Swift code doesn't change: `import customerio_reactnative`, `import CioMessagingPushAPN` or
`import CioMessagingPushFCM` work as before. FCM apps that get FirebaseMessaging through the `fcm` subspec now
get it from Firebase's Swift package. Import `FirebaseCore` and `FirebaseMessaging` from it, in place of
`import Firebase` (only those two are tested), and keep `import CioFirebaseWrapper`, which provides
`MessagingPushFCM.initialize`.

### A4. React Native Firebase

React Native Firebase supplies FirebaseMessaging, so leave out the `fcm` subspec (no push subspec, or
`fcm-core`, which is now a no-op). Tested on React Native 0.88 with React Native Firebase 26.4.2 in both of its
CocoaPods setups, and with 27.2.0 in its default:

- **Its default, Firebase from Swift packages**: needs React Native Firebase 26.3.3 or later (26.1 to 26.3.2
  fail after `pod install` without this SDK too) and `use_frameworks! :linkage => :dynamic`, as React Native
  Firebase requires.
- **Firebase from pods**: `$RNFirebaseDisableSPM = true` (and `$RNFirebaseAsStaticFramework = true`) at the top
  of the Podfile, with `use_frameworks! :linkage => :static`. With Xcode 27.2, add the deployment-target helper
  ([guide](cocoapods-deployment-target-normalization.md)): PromisesObjC, a pod Firebase depends on, targets iOS 9.

In the AppDelegate, call `FirebaseApp.configure()` before `MessagingPushFCM.initialize`, importing
`FirebaseCore`, `CioMessagingPushFCM` and `CioFirebaseWrapper`. React Native Firebase's messaging module reads
the AppDelegate's `window` at launch, so an AppDelegate without one (React Native 0.88's template) needs
`var window: UIWindow?`.

## B. Move to React Native's Swift Package Manager mode

Every native library in the app must work in this mode: React Native builds the whole app one way or
the other. A library works when it ships a `Package.swift`, provides a SwiftPM autolinking plugin, or can
be converted with `npx react-native spm scaffold`. If one of your libraries can't be built, use A.

### B1. Convert the app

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

### B2. Move your subspecs to gradle.properties

In SwiftPM mode, the SDK's SwiftPM plugin reads these keys from `android/gradle.properties` next to your
app's `package.json`, the same keys the Android build uses:

| 7.x Podfile subspec | 8.0 |
|---|---|
| `nopush`, `apn`, `fcm`, `fcm-core` | Nothing. MessagingPushAPN and MessagingPushFCM are both linked; your AppDelegate picks one, as before. FCM apps add Firebase themselves (B4). |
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

### B3. Add customerio-ios to your app extensions

React Native's packages reach your app target only, so app extensions add customerio-ios themselves.
In Xcode, open **File > Add Package Dependencies**, enter
`https://github.com/customerio/customerio-ios.git`, and choose **Up to Next Major Version** from the major
version of `cioNativeiOSSdkVersion` in `node_modules/customerio-reactnative/package.json` (for example
`5.0.0`). The SDK pins an exact version, and SwiftPM resolves your range to it, including after SDK updates
within the major version.

- **Notification Service Extension** (rich push): add **MessagingPushAPN** or **MessagingPushFCM** to
  the extension target. This replaces the `customerio-reactnative-richpush` pod.
- **Live Activity widget**: add **LiveActivities_Attributes** and **LiveActivities_Templates** to the
  widget target. This replaces the `CustomerIOLiveActivitiesAttributes` and
  `CustomerIOLiveActivitiesTemplates` pods.

The extension code doesn't change.

### B4. Firebase (FCM apps only)

The SDK links Customer.io's Firebase adapter, which finds FirebaseMessaging at runtime and brings no
Firebase of its own. APN apps get no Firebase.

Add `https://github.com/firebase/firebase-ios-sdk` in **File > Add Package Dependencies** and add
**FirebaseMessaging** to your app target.

Without FirebaseMessaging in the app, `MessagingPushFCM.initialize` stops the app at launch, as in 7.x.

### B5. Build

```bash
npx react-native run-ios
```

After you change a module switch in `gradle.properties`, run `npx react-native spm update` before
building; the next build uses the new modules. If you build without it, React Native updates the SDK's
package during that build, after Xcode has already loaded the old one, so that build stops with "its Swift
package changed during this build, which still compiled the old one. Build again", and the next build uses
the new modules. (`spm update` also adds the build phase that makes this check: run it once after
installing or updating the SDK.) React Native 0.88 doesn't notice a `gradle.properties` created after the
last sync at all, so run `spm update` in that case.

#### CI

- Replace `pod install` with `npx react-native spm update` after `npm ci`.
- Build with `-project ios/YourApp.xcodeproj` instead of `-workspace`.
- Optionally cache `~/Library/Caches/ReactNative/spm-artifacts`, where React Native downloads its
  prebuilt frameworks.

## Troubleshooting

- **`pod install` stops with "customerio-reactnative 8 gets customerio-ios from its Swift package and
  can't be installed with customerio-ios's CocoaPods pods"**: remove the Podfile lines it names (A2).
- **"Package.swift is missing for library …"** (SwiftPM mode): another library doesn't support SwiftPM
  mode. Run `npx react-native spm scaffold` and keep the result with `npx patch-package <library>`, ask the
  library's maintainer to ship a `Package.swift`, or use CocoaPods (A).
- **Location or geofence calls do nothing on iOS**: set the switch (A1 or B2), then run `pod install` or
  `npx react-native spm update`, and rebuild.
- **`NativeLiveActivities` can't be found when compiling the AppDelegate or SceneDelegate**: turn on live
  activities (A1 or B2).
- **Undefined symbols for `CioLocationGeofence` or `CioLocation` after turning a module off**: code
  guarded by `#if canImport(...)` can still see the module an earlier build left in DerivedData.
  Clean the build folder (**Product > Clean Build Folder**) once.
