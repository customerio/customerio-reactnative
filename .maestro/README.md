# React Native iOS scene push E2E

`run_scene_push.sh` generates the scene-capable React Native 0.88 host that the
wrapper supports, installs the current wrapper package into it, and runs
black-box Maestro notification-tap tests from terminated and warm app states.
The JavaScript listener is registered before `CustomerIO.initialize`, and each
assertion requires the exact Customer.io destination to reach React Native
Linking.

The scene host installs the native bridge before React Native starts. This is
what lets the wrapper buffer a terminated-app notification URL until the
JavaScript listener and `CustomerIO.initialize` are ready.

The checked-in payload uses `simctl push` so the destination is deterministic
and does not require changing a shared Customer.io campaign. It validates the
client routing path, not backend `sent`, `delivered`, or `opened` metrics. Those
metrics remain a separate remote E2E lane using a real workspace and APNs.

Run with Maestro 2.8.0 and a booted iPhone simulator:

```bash
.maestro/run_scene_push.sh
```

The script uses `E2E_DEVICE_ID` or `E2E_SIMULATOR_NAME` when set. Otherwise it
takes a booted iPhone on the iOS runtime named by `E2E_IOS_RUNTIME_MAJOR`
(default 27), then the newest numbered iPhone Pro on that runtime, then any
iPhone, so CI keeps working when runner images rename their simulators.

Three settings choose how the host is built, as customers' apps are:

- `E2E_IOS_INTEGRATION`: `swiftpm` (default) converts the host to React Native's
  Swift Package Manager mode; `cocoapods` keeps CocoaPods with a 7.x Podfile
  (the push provider's and `liveactivities` subspecs, default linkage).
- `E2E_HOST_LIFECYCLE`: `scene` (default) is the React Native 0.88 scene host
  above, running both the acknowledged handler (`setDeepLinkHandler`) and
  Linking modes; `appdelegate` is React Native 0.84's AppDelegate-only
  template on CocoaPods, with React Native's Linking entry points in its
  AppDelegate, running the Linking mode (the acknowledged handler is for scene
  hosts). Run it with `E2E_IOS_RUNTIME_MAJOR=26`: iOS 27 stops an app built
  with its SDK at launch unless it adopts the scene lifecycle.
- `E2E_PUSH_PROVIDER`: `apn` (default); `fcm` on CocoaPods uses the `fcm`
  subspec, with Firebase as pods and the example's Firebase configuration.
  `simctl push` delivers the same payload to the FCM app, so the tap goes
  through Customer.io's FCM push handling without Firebase delivering it.

CI runs the SwiftPM and CocoaPods scene lanes. On the AppDelegate host, a
push tapped while the app is terminated doesn't reach React Native Linking: the
SDK hands the link to the AppDelegate before React Native listens, the same as
with 7.x. Warm taps and ordinary URLs do reach it, so that lane runs locally.
