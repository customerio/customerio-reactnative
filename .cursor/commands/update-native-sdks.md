# Update Customer.io native SDKs

Update the Customer.io **iOS** and/or **Android** native SDK versions used by this React Native library.

## Where versions are defined

| Platform | File | What to change |
|----------|------|----------------|
| **iOS** | `package.json` | `cioNativeiOSSdkVersion` |
| **Android** | `android/gradle.properties` | `customerio.reactnative.cioSDKVersionAndroid=x.y.z` |

- iOS version is read from `package.json` by the SwiftPM autolinking plugin (`spm/autolinking-plugin.js`), which pins customerio-ios to it in the generated Package.swift, and by the example's `example/scripts/setup_ios_project.rb` for the extension and widget targets. `CioFirebaseWrapper` ships in customerio-ios, so it uses the same version.
- Android version is read by `android/build.gradle` as `ext.cioAndroidSDKVersion` from `gradle.properties`.

## Steps

1. **Decide target versions**
   - Check latest releases (optional):
     - iOS: https://github.com/customerio/customerio-ios/releases
     - Android: https://github.com/customerio/customerio-android/releases
   - Use tag version without leading `v` (e.g. `4.1.3`, `4.15.2`).

2. **Update iOS native SDK**
   - In **`package.json`**, set:
     - `"cioNativeiOSSdkVersion": "= X.Y.Z"` (e.g. `"= 4.1.3"`). Keep the `= ` prefix: the plugin requires an exact version and pins customerio-ios with SwiftPM's `exact:`.

3. **Update Android native SDK**
   - In **`android/gradle.properties`**, update the line:
     - `customerio.reactnative.cioSDKVersionAndroid=<new version>` (e.g. `4.15.2`). Single `=`, no space.

4. **Verify**
   - From repo root:
     - `npm ci`
