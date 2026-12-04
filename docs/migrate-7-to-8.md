# Migrating from 7.x to 8.0

Version 8.0 changes how the native Customer.io iOS SDK (customerio-ios) reaches your app. Android and the
JavaScript API are unchanged.

## What changed

- **customerio-ios comes from its Swift package, never from a CocoaPods pod.** CocoaPods' central
  repository (trunk) stops accepting new versions on December 2, 2026, so new customerio-ios versions
  can't be published there. 7.4.0 ships customerio-ios 5.3.1 as pods.
- **Your app can keep CocoaPods.** `pod install` adds customerio-ios to the SDK's pod as a Swift package,
  through React Native's `spm_dependency`. Or move to React Native's Swift Package Manager mode
  (`npx react-native spm`), which builds every native library as a Swift package.
- **No Customer.io pod is installed.** Podfile lines for customerio-ios's own pods (`CustomerIO*`,
  `CioFirebaseWrapper`, `CustomerIOLiveActivities*`) stop `pod install` with a message saying what replaces
  them.
- **Your Podfile's subspecs keep working.** On CocoaPods, the 7.x subspecs choose the push provider and the
  optional iOS modules (location, geofence, live activities) as before, and Podfile globals can make the same
  choices. `android/gradle.properties` still only affects Android there. Swift Package Manager mode reads the
  choices from `android/gradle.properties`. Only what you choose is linked, as in 7.x.

## Before you start

- **React Native with the New Architecture:** 0.79 or later on CocoaPods, 0.88 or later in Swift
  Package Manager mode. On CocoaPods, React Native before 0.79 doesn't register the SDK's
  TurboModules; 7.x fails the same way there.
- **Expo apps** update customerio-expo-plugin to 5.0, the plugin release that works with customerio-reactnative
  8.0, together with this package, and follow the plugin's
  [migration guide](https://github.com/customerio/customerio-expo-plugin/blob/main/docs/migrate-4-to-5.md).
- **Xcode 16 or later.** customerio-ios's Swift package depends on `customerio/jist` 0.1.0, whose manifest
  declares `swift-tools-version: 6.0`, and Xcode before 16 can't resolve it.
- **CI with restricted network access:** Xcode fetches customerio-ios and its dependencies from GitHub when it
  resolves Swift packages, on CocoaPods too. The build machine needs to reach these repositories on github.com:
  `customerio/customerio-ios`, `customerio/cdp-analytics-swift`, `customerio/jist`,
  `LaunchDarkly/swift-eventsource`, `segmentio/sovran-swift` and `segmentio/jsonsafeencoding-swift`.
- **Apps using React Native Firebase** keep CocoaPods (A); see A4. React Native Firebase ships no
  `Package.swift`, so it doesn't build in React Native's Swift Package Manager mode.

## 1. Update the package

```bash
npm install customerio-reactnative@^8
```

Then follow **A** to keep CocoaPods, or **B** to move to Swift Package Manager mode.

## A. Keep CocoaPods

### A1. Your Podfile's subspecs

Your 7.x Podfile needs no changes: each subspec links what it did in 7.x, now from customerio-ios's Swift
package.

| 7.x Podfile subspec | 8.0 |
|---|---|
| none, or `nopush` | MessagingPush, with no push provider. |
| `apn` | MessagingPushAPN. |
| `fcm` | MessagingPushFCM, and the FirebaseMessaging pod (8.7 up to, not including, 14), as in 7.x, so it shares one Firebase with your app's other Firebase pods. FirebaseMessaging's last pod is 12.19.0, so this stays on Firebase 12; to move to Firebase 13, follow [Moving iOS FCM to Firebase 13](move-fcm-to-firebase-13.md). With React Native Firebase, use `fcm-core` (A4). |
| `fcm-core` | MessagingPushFCM, with your app's own FirebaseMessaging: from Firebase's Swift package on the app target (Firebase 13 and later), React Native Firebase, or your own Firebase pods. |
| `location`, `geofence`, `liveactivities` | That module (geofence turns on location as well). |

`pod install` stops if you combine `apn` with `fcm` or `fcm-core`. Podfile globals at the top of
`ios/Podfile`, before any target, make the same choices; the subspecs add to them:

```ruby
# ios/Podfile, at the top
$customerio_push_provider = 'apn' # or 'fcm-core', 'fcm'
$customerio_location_enabled = true
$customerio_geofence_enabled = true
$customerio_live_activities_enabled = true
```

On CocoaPods, iOS ignores `android/gradle.properties`, as in 7.x: its location and geofence keys still turn
those modules on for Android only. Run `pod install` after changing a subspec or global. A module that is off is still callable from JavaScript, as in 7.x without the subspec:
location and geofence calls do nothing, without an error or a warning; the live activity `start`, `update`
and `end` calls reject with `live_activity_module_unavailable`, and `handleWidgetUrl` returns the URL
unchanged.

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

If your app gets the SDK from a folder not named `customerio-reactnative` (a workspace package or a `file:`
link), name its podspec by absolute path in `react-native.config.js` first (see Troubleshooting). Expo apps need
the package in a real folder named `customerio-reactnative` instead (see Troubleshooting).

If your Podfile sets `install! 'cocoapods', :skip_pods_project_generation => true`, CocoaPods generates no Pods
project, so `pod install` can't add customerio-ios to the SDK's pods. Whatever generates your projects must add the
Swift package `https://github.com/customerio/customerio-ios.git`, at exactly the version `cioNativeiOSSdkVersion`
names in `node_modules/customerio-reactnative/package.json`, to the targets that build these pods:

- `customerio-reactnative`: `DataPipelines`, `MessagingInApp` and `MessagingInbox`; the push provider's products
  (`MessagingPushAPN`, or `MessagingPushFCM` and `CioFirebaseWrapper`), or `MessagingPush` without one; and the
  modules you turn on (`Location`, `LocationGeofence`, and `LiveActivities` with `LiveActivities_Attributes` and
  `LiveActivities_Templates`).
- `customerio-reactnative-richpush`: `MessagingPushAPN`, or `MessagingPushFCM` with the `fcm` subspec.

It works without `use_frameworks!` and with static or dynamic frameworks (Firebase's pods need frameworks,
below). Keep building the
`.xcworkspace`. Building `ios/Pods/Pods.xcodeproj` on its own, as some scripts and pod-prebuilding tools do, fails
with `Packages are not supported when using legacy build locations`, because the Pods project now has a Swift
package. If your Podfile requires the 7.x deployment-target helper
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

If `bundle exec pod install` fails with `cannot load such file -- kconv` on Ruby 3.4 or later, with or without
this SDK, add `gem 'nkf'` to your Gemfile and run `bundle install`: older React Native templates (such as 0.79's)
don't list it.

Your Swift code doesn't change: `import customerio_reactnative`, `import CioMessagingPushAPN`, or
`import CioMessagingPushFCM` with `import CioFirebaseWrapper`, work as before. Firebase's pods, such as the
`fcm` subspec's FirebaseMessaging, need `use_frameworks!` as in 7.x and, with Xcode 27, the deployment-target
helper: PromisesObjC, a pod Firebase depends on, targets iOS 9. FirebaseMessaging from Firebase's Swift package,
with `fcm-core`, needs neither.

### A4. React Native Firebase

React Native Firebase supplies FirebaseMessaging, so use the `fcm-core` subspec, as in 7.x, in place of
`fcm`. Tested on React Native 0.88 with React Native Firebase 26.4.2 in both of its
CocoaPods setups, and with 27.2.0 in its default:

- **Its default, Firebase from Swift packages**: needs React Native Firebase 26.3.3 or later (26.1 to 26.3.2
  fail after `pod install` without this SDK too) and `use_frameworks! :linkage => :dynamic`, as React Native
  Firebase requires.
- **Firebase from pods**, React Native Firebase 26 only (27 stops `pod install` with this flag):
  `$RNFirebaseDisableSPM = true` (and `$RNFirebaseAsStaticFramework = true`) at the top of the Podfile, with
  `use_frameworks! :linkage => :static`. With Xcode 27.2, add the deployment-target helper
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
| none, or `nopush` | Nothing: MessagingPush, with no push provider. |
| `apn` | `customerio_push_provider=apn` |
| `fcm`, `fcm-core` | `customerio_push_provider=fcm`. Your app adds FirebaseMessaging (B4). |
| `location` | `customerio_location_enabled=true` |
| `geofence` | `customerio_geofence_enabled=true` (turns on location as well) |
| `liveactivities` | `customerio_live_activities_enabled=true` |

```properties
# android/gradle.properties
customerio_push_provider=apn
customerio_location_enabled=true
customerio_geofence_enabled=true
customerio_live_activities_enabled=true
```

By default there's no push provider (the SDK links MessagingPush on its own) and every module is
off; the Android build ignores `customerio_push_provider`. Module values follow Gradle's rules: `true`, `y` and `1` turn a module on.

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

With `customerio_push_provider=fcm`, the SDK links MessagingPushFCM and Customer.io's Firebase adapter,
which finds FirebaseMessaging at runtime and brings no Firebase of its own. APN apps get no Firebase.

Add `https://github.com/firebase/firebase-ios-sdk` in **File > Add Package Dependencies** and add
**FirebaseMessaging** to your app target.

Without FirebaseMessaging in the app, `MessagingPushFCM.initialize` stops the app at launch, as in 7.x.

### B5. Build

```bash
npx react-native run-ios
```

After you change the push provider or a module switch in `gradle.properties`, run `npx react-native spm update` before
building; the next build uses the new modules. If you build without it, React Native updates the SDK's
package during that build, after Xcode has already loaded the old one, so that build stops with "its Swift
package changed during this build, which still compiled the old one. Build again", and the next build uses
the new modules. (`spm update` also adds the build phase that makes this check: run it once after
installing or updating the SDK.) React Native 0.88.0 doesn't notice a `gradle.properties` created after the
last sync at all, so run `spm update` in that case.

#### CI

- Replace `pod install` with `npx react-native spm update` after `npm ci`.
- Build with `-project ios/YourApp.xcodeproj` instead of `-workspace`.
- Optionally cache `~/Library/Caches/ReactNative/spm-artifacts`, where React Native downloads its
  prebuilt frameworks.

## If you commit `Package.resolved`

Xcode records the Swift package versions it resolved in `Package.resolved`, under `xcshareddata/swiftpm` in
`ios/YourApp.xcworkspace` (in Swift Package Manager mode, in `ios/YourApp.xcodeproj/project.xcworkspace`).
`pod install` doesn't update it. After this upgrade, and after every later update of this package that changes
`cioNativeiOSSdkVersion`, resolve once and commit the updated file: build in Xcode, or run
`xcodebuild -resolvePackageDependencies -workspace ios/YourApp.xcworkspace -scheme YourApp`
(`-project ios/YourApp.xcodeproj` in Swift Package Manager mode). Otherwise a CI build with
`-onlyUsePackageVersionsFromResolvedFile` or `-disableAutomaticPackageResolution` fails with
`an out-of-date resolved file was detected`.

## Troubleshooting

- **`pod install` stops with "customerio-reactnative 8 gets customerio-ios from its Swift package and
  can't be installed with customerio-ios's CocoaPods pods"**: remove the Podfile lines it names (A2). For a
  module or push pod in the app target (`CustomerIOLocation`, `CustomerIOLocationGeofence`,
  `CustomerIOLiveActivities`, `CustomerIOMessagingPushAPN`, `CustomerIOMessagingPushFCM`, `CioFirebaseWrapper`), turn
  that module or push provider on with its subspec or Podfile global instead (A1), or it leaves the app. The error
  lists the switch for each one.
- **`pod install` stops with "customerio-reactnative needs React Native 0.79 or later on iOS"**: below 0.79,
  React Native doesn't register the SDK's TurboModules on iOS, so the app would build and the SDK would do nothing
  there (7.x behaves the same). Update React Native to 0.79 or later (Expo SDK 53 or later for Expo apps), then run
  `pod install` again. The version comes from the `package.json` in the React Native folder your Podfile's
  `use_react_native!` points at.
- **`pod install` stops because an app target installs customerio-reactnative-richpush, or CocoaPods finds
  two sources for it**: your app gets the SDK from a folder not named `customerio-reactnative` (a workspace
  package or a `file:` link), and React Native's autolinking took the rich push podspec, as 7.x's did. Name
  the SDK's podspec by its absolute path in your app's `react-native.config.js` (a relative path fails
  `pod install`), and point the extension's `:path` at the same folder:

  ```js
  const path = require('path');

  module.exports = {
    dependencies: {
      'customerio-reactnative': {
        platforms: {
          ios: {
            // The folder that holds the SDK, here packages/customerio-reactnative next to this file.
            podspecPath: path.join(__dirname, 'packages/customerio-reactnative/customerio-reactnative.podspec'),
          },
        },
      },
    },
  };
  ```

  Expo's autolinking doesn't read `react-native.config.js`, so Expo apps need the package in a real folder named
  `customerio-reactnative`. A symlink with that name doesn't help when it points at a folder with another name:
  Expo's autolinking goes by the real folder. Install the package from npm, or run `npm pack` in its folder and
  install the `.tgz` it makes.
- **"Package.swift is missing for library …"** (SwiftPM mode): another library doesn't support SwiftPM
  mode. Run `npx react-native spm scaffold` and keep the result with `npx patch-package <library>`, ask the
  library's maintainer to ship a `Package.swift`, or use CocoaPods (A).
- **Location or geofence calls do nothing on iOS**: set the switch (A1 or B2), then run `pod install` or
  `npx react-native spm update`, and rebuild.
- **`No such module 'CioMessagingPushAPN'` (or `CioMessagingPushFCM`) when compiling the AppDelegate**:
  choose that push provider (A1 or B2), then run `pod install` or `npx react-native spm update`.
- **`NativeLiveActivities` can't be found when compiling the AppDelegate or SceneDelegate**: turn on live
  activities (A1 or B2).
- **Undefined symbols for `CioLocationGeofence` or `CioLocation` after turning a module off**: code
  guarded by `#if canImport(...)` can still see the module an earlier build left in DerivedData.
  Clean the build folder (**Product > Clean Build Folder**) once.
- **A release archive fails with `Signing for "Customer.io_CioMessagingPushAPN" requires a development team`**
  (or another `Customer.io_<module>` target): those targets are the resource bundles of customerio-ios's Swift
  package, which hold each module's privacy manifest. Xcode signs Swift package targets with automatic signing, so
  when your build command passes one signing identity to the whole build, such as fastlane's
  `gym(codesigning_identity: ...)` or `xcodebuild CODE_SIGN_IDENTITY=...`, the bundles get that identity but no team.
  This happens even if your project uses automatic signing. In 7.x they came from customerio-ios's pods, and
  CocoaPods doesn't sign resource bundles. The simplest fix is to drop the build-wide identity and pass only your
  team, `DEVELOPMENT_TEAM=TEAMID` (on the `xcodebuild` command or in gym's `xcargs`). If every target in your app,
  extensions included, already has a provisioning profile set, you can keep the identity instead: add
  `CODE_SIGN_STYLE=Manual` to the same command and give the identity's full name, which includes your team ID, for
  example `gym(codesigning_identity: 'Apple Distribution: Your Company (TEAMID)', xcargs: 'CODE_SIGN_STYLE=Manual')`
  or `xcodebuild archive ... CODE_SIGN_IDENTITY='Apple Distribution: Your Company (TEAMID)' CODE_SIGN_STYLE=Manual`.
  A generic name such as `'Apple Distribution'` still fails. `CODE_SIGN_STYLE` on the command line applies to every
  target, so a target that signs automatically then fails with `requires a provisioning profile`. You can also set
  signing on each target in your project instead. A team set in your project or Podfile doesn't help, since project
  and Podfile settings don't reach Swift package targets; settings on the build command do. If your build command
  doesn't pass a signing identity, you don't need to change anything.
