# React Native Sample App for Customer.io SDK

This React Native sample app demonstrates how to integrate and use the [Customer.io React Native SDK](https://customer.io/docs/sdk/react-native/). It includes example implementations for push notifications using Apple Push Notification Service (APNs) or Firebase Cloud Messaging (FCM), depending on how the app is initialized.

---

## 📦 SDK Usage Overview

All `CustomerIO.*` calls are located in [`src/App.tsx`](src/App.tsx) for easy reference. Other parts of the app are unrelated to SDK functionality.

---

## 📱 iOS SDK Integration

Key files involved in the native iOS setup:

- [`android/gradle.properties`](android/gradle.properties): Customer.io's iOS push provider and optional modules (location, geofence, live activities), which the app's Swift Package Manager setup reads; Android reads the location and geofence keys too
- [`scripts/setup_ios_project.rb`](scripts/setup_ios_project.rb): adds customerio-ios to the Notification Service Extension, push carousel extension and Live Activity widget, and Firebase to the FCM app
- [`ios/SampleApp/AppDelegate.swift`](ios/SampleApp/AppDelegate.swift): Push initialization and Universal Links
- [`ios/NotificationServiceExtension/NotificationService.swift`](ios/NotificationServiceExtension/NotificationService.swift): Rich push implementation
- [`ios/PushCarouselContentExtension/NotificationViewController.swift`](ios/PushCarouselContentExtension/NotificationViewController.swift): Push carousels

> **Note:** You'll see FCM- and APN-specific code snippets. This is intentional to demonstrate the setup differences.

---

## 🚀 Build and Run

### Prerequisites

1. **React Native Environment**

   - Follow the [React Native environment setup guide](https://reactnative.dev/docs/environment-setup).
   - Minimum iOS version: **16.4+**

1. **Customer.io Account & Push Configuration**

- If you don't have Customer.io account, [sign up](https://fly.customer.io/signup) for a free account.

1. Follow the [Quick Start Guide](https://docs.customer.io/sdk/react-native/quick-start-guide/) to setup your Customer.io workspace for push notifications and obtain API Key

### Initialize the Project

Run the following one-time setup:

```bash
# Clone the Repo
git clone https://github.com/customerio/customerio-reactnative

cd customerio-reactnative/example
./scripts/sample-apps-init.sh      # Initializes Android + iOS with APN setup
# OR
./scripts/sample-apps-init.sh fcm # Initializes Android + iOS with FCM setup
```

### Add Your Site ID & API Key

Set your credentials in the following files:

- `ios/NotificationServiceExtension/Env.swift`
- `src/env.ts`

### Code Signing and Provisioning

Update provisioning profiles and bundle IDs to match your own app setup.

> **Customer.io dev team:** Search for `RN SampleApp Push Setup` in 1Password to access signing credentials.

### Run the App

```bash
cd customerio-reactnative/example # Navigate to the example folder

npm run ios     # Builds and runs on iOS
npm run android # Builds and runs on Android
```

On Android, `npm run android` builds the `token` flavor, which registers the FCM token. `npm run android:fid` builds the `fid` flavor, which registers the Firebase Installation ID (FID) instead.

On iOS with the FCM setup, the `SampleApp` scheme registers the FCM token and the `SampleApp FID` scheme registers the FID. FID needs FirebaseMessaging 12.19.0 or later; the setup script adds Firebase from version 13.2.0.

---

## 🔁 Switching Between APNs and FCM (iOS Only)

To switch the app configurations between APN and FCM:

1. Close Xcode.
2. Navigate to the example folder:

   ```bash
   cd customerio-reactnative/example
   ```

3. Run one of the following:
   - For **APNs**:
     ```bash
     bundle exec ruby scripts/setup_ios_project.rb apn --fresh && npm run spm:ios
     ```
   - For **FCM**:
     ```bash
     bundle exec ruby scripts/setup_ios_project.rb fcm --fresh && npm run spm:ios
     ```

---

## 📚 Push Carousels

The `PushCarouselContentExtension` target draws push carousels on iOS.
[`push-carousels/carousel.apns`](push-carousels/carousel.apns) is a five-card carousel you can send to the simulator
without a Customer.io workspace, with the APN setup:

1. Sign in, tap **Request Push Notification Permission** and allow notifications, then restart the app, so deep
   links can reach the signed-in screens.
2. Put the app in the background, then from `example/` run
   `xcrun simctl push booted io.customer.ami push-carousels/carousel.apns`.
3. Touch and hold the notification.

Cards 1, 2 and 3 open Settings, Inbox Messages and Visual Inbox. Card 4 has no link, so it opens the message's link
(Home).

---

## 🛠️ Troubleshooting

### `npm run ios` fails to build

- Common causes include provisioning profile issues or simulator mismatches.
- Best approach: open `ios/SampleApp.xcodeproj` in Xcode to inspect the error.
- "Package.swift is missing for library …" after an `npm install`: run `npm run spm:ios` again. It
  re-creates the `Package.swift` files React Native scaffolds for libraries that ship none.
- "its Swift package changed during this build": build again. A changed module switch in
  `android/gradle.properties` takes effect from the next build.

If it’s a simulator issue:

```bash
cd customerio-reactnative/example # Navigate to the example folder

npm run ios -- --simulator "iPhone 16 Pro (18.0)"
```

Replace with your simulator’s actual name and iOS version.  
To list available simulators:

```bash
xcrun simctl list devices
```

---

## 🧰 Sample App Maintenance

> For Customer.io mobile dev team or other developers interested in the sample app itself.

### App Names

If there is a need to update any of the app names, it should be updated in:

- `ios/SampleApp/BuildSettings/(apn|fcm)/Common.xcconfig`: `INFOPLIST_KEY_CFBundleDisplayName`
- `customerio-reactnative/index.js`: `AppRegistry.registerComponent(...)`
- `customerio-reactnative/example/android/app/src/main/java/io/customer/rn_sample/fcm/MainActivity.kt`: `getMainComponentName`
- `customerio-reactnative/example/src/env.ts.sample`: Keys of the `AppEnvValues` object

### iOS Project Structure

The iOS app builds with React Native's Swift Package Manager mode and supports both APN and FCM using
`.xcconfig` files and links.

**Key Concepts:**

- `SampleApp.xcodeproj.tracked` is the committed project. It already carries React Native's Swift
  Package Manager setup (`react-native spm add`).
- `SampleApp.xcodeproj` is untracked. `scripts/setup_ios_project.rb (apn|fcm)` creates it from the
  tracked project and:
  - links each target's `.xcconfig` for the provider, which sets app ids and preprocessor flags like
    `USE_APN` or `USE_FCM`;
  - sets `customerio_push_provider` in `android/gradle.properties`, which picks the SDK's push product;
  - adds customerio-ios to the Notification Service Extension (MessagingPushAPN or MessagingPushFCM),
    the push carousel extension (MessagingPushCarousel) and the Live Activity widget, Up to Next Major
    from the major version in the SDK's `package.json`;
  - adds Firebase Messaging to the FCM app.
- `npm run spm:ios` then scaffolds `Package.swift` files for libraries that ship none and generates
  React Native's Swift packages, including the SDK's (see the SDK's `spm/autolinking-plugin.js`).
- `ios/Podfile` holds no pods; React Native's CLI finds the iOS project through it.
- `@react-native-async-storage/async-storage` has no Swift Package Manager support, so iOS keeps the
  app's settings through React Native's `Settings` module (`src/services/storage.ts`). An iOS install
  upgraded from a 7.x build of the sample starts at Login with default settings.

```bash
cd customerio-reactnative/example
bundle exec ruby scripts/setup_ios_project.rb apn --fresh # or fcm
npm run spm:ios
```

### Managing `SampleApp.xcodeproj`

This file is untracked so the provider-specific packages stay out of the committed project.

To track meaningful edits:

1. Ensure your changes apply to both APN and FCM builds.
2. Run:

   ```bash
   cd customerio-reactnative/example # Ensure you are in the example folder

   ./scripts/track_ios_project_changes.sh
   ```

   This copies `SampleApp.xcodeproj` to `SampleApp.xcodeproj.tracked` without the provider-specific
   packages. Review the diff before committing.

---

## 📚 Resources

- [React Native SDK Docs](https://customer.io/docs/sdk/react-native/)

---

## 🧪 Contributing

Pull requests and feedback are welcome. Please ensure your updates are consistent across both FCM and APN setups.

---
