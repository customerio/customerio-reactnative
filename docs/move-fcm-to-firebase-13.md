# Moving iOS FCM to Firebase 13

For apps that install their pods with CocoaPods and use FCM on iOS.

Firebase stopped publishing CocoaPods pods after 12.19.0. Firebase 13 and later ship only as a Swift package. The
`fcm` subspec installs the FirebaseMessaging pod, as in 7.x, so an app on it stays on Firebase 12 and gets no more
Firebase fixes. The `fcm-core` subspec links the same Customer.io FCM support and leaves FirebaseMessaging to your
app, which can then add it from Firebase's Swift package.

Apps in React Native's Swift Package Manager mode already add FirebaseMessaging from Firebase's package (see the
README). Expo apps follow [customerio-expo-plugin](https://github.com/customerio/customerio-expo-plugin)'s docs.

## 1. Check your other pods

Firebase's package brings its own copies of Google's libraries: GoogleUtilities, GoogleDataTransport, nanopb and
Promises. They can't be linked next to the same libraries from pods. Without frameworks the build fails with
`Redefinition of module 'FBLPromises'`; with dynamic frameworks it builds with two copies of GoogleUtilities and
Promises, which the Objective-C runtime reports as duplicate classes.

So look at the `PODS` section of `ios/Podfile.lock`, setting aside FirebaseMessaging and the pods listed under it
(on `fcm`, this SDK brings those). If another pod is a Firebase pod, or lists `GoogleUtilities`,
`GoogleDataTransport`, `nanopb` or `PromisesObjC` as a dependency (Google Sign-In does, through `AppCheckCore`, and
so does ML Kit), keep Firebase on pods for now and stay on `fcm`.

With React Native Firebase, use `fcm-core` and let React Native Firebase supply FirebaseMessaging; don't add
Firebase's package yourself. Firebase 13 comes with React Native Firebase 27 (26 uses Firebase 12). The
[7.x to 8.0 guide](migrate-7-to-8.md#a4-react-native-firebase) has the setup.

## 2. Switch

1. In `ios/Podfile`, change `customerio-reactnative/fcm` to `customerio-reactnative/fcm-core` (or
   `$customerio_push_provider = 'fcm'` to `'fcm-core'`).
2. Open `ios/YourApp.xcworkspace` in Xcode. In **File > Add Package Dependencies**, enter
   `https://github.com/firebase/firebase-ios-sdk.git`, choose **Up to Next Major Version** from `13.0.0`, and add
   **FirebaseMessaging** to your app target only. The Notification Service Extension keeps its
   `customerio-reactnative-richpush` pod.
3. Install, then build the `.xcworkspace` as before:

   ```bash
   cd ios && pod install
   ```

4. Commit `ios/YourApp.xcodeproj/project.pbxproj` and `ios/Podfile.lock`, and
   `ios/YourApp.xcworkspace/xcshareddata/swiftpm/Package.resolved` if you commit it.

Your Swift code doesn't change: `import FirebaseCore`, `import FirebaseMessaging`, `import CioMessagingPushFCM` and
`import CioFirebaseWrapper` resolve as before, and `FirebaseApp.configure()` still comes before
`MessagingPushFCM.initialize`. For your app's own Firebase calls, see Firebase's
[release notes](https://firebase.google.com/support/release-notes/ios) for 13.0.

## Requirements

- Firebase 13's own: Xcode 26.2 or later, and iOS 15 or later.
- CI needs to reach github.com for Firebase's repositories and dl.google.com for its prebuilt binaries.
- `use_frameworks!` and the [deployment-target helper](cocoapods-deployment-target-normalization.md) are no longer
  needed for Firebase. Keep them if other pods need them.
- Keep `-ObjC` in the app target's **Other Linker Flags** (React Native's template sets it).

## Troubleshooting

- **The app stops at launch with "MessagingPushFCM needs FirebaseMessaging, but it isn't linked into the app"**: add
  FirebaseMessaging to the app target (**General > Frameworks, Libraries, and Embedded Content**), and keep `-ObjC`.
- **`Redefinition of module 'FBLPromises'`, or `Class FIRApp is implemented in both` at launch**: Firebase or Google's
  libraries come both from pods and from Firebase's package (step 1).
