#!/usr/bin/env bash
# Builds a stock React Native template app that depends on this package, the way the README tells
# customers to install it on iOS, and checks the Release app links the bridge with the optional modules
# the mode asks for.
#
# Usage: scripts/build-ios-template-host.sh <modules-off|modules-on>
#   modules-off  build with the optional modules off (the default for a new app)
#   modules-on   turn on location, geofence and live activities: in android/gradle.properties in SwiftPM mode,
#                with Podfile globals on CocoaPods
#
# Environment:
#   RN_VERSION           React Native and template version to generate (default 0.88.0)
#   RN_CLI_VERSION       @react-native-community/cli version that runs `init` (default 20.2.0)
#   CIO_IOS_INTEGRATION  swiftpm (default): convert to React Native's Swift Package Manager mode;
#                        cocoapods: keep CocoaPods, add a rich push extension with
#                        customerio-reactnative-richpush/apn and a push carousel extension, and run
#                        `pod install`
#   CIO_USE_FRAMEWORKS   cocoapods only: none (default), static or dynamic, as USE_FRAMEWORKS
#   CIO_PUSH_PROVIDER    none (default), apn or fcm, plus fcm-core on cocoapods: swiftpm sets
#                        customerio_push_provider in android/gradle.properties, cocoapods names the 7.x subspec
#                        (fcm-core also gets FirebaseMessaging from Firebase's Swift package, unless CIO_FIREBASE_PODS)
#
# On CocoaPods, android/gradle.properties always turns location and geofence on, as a 7.x app with them on for
# Android only, and iOS must still get them only from the Podfile.
#   CIO_SECOND_APP_TARGET cocoapods only: 1 adds a second app target whose 7.x subspec differs from the
#                        first's (location vs liveactivities) and builds both in one scheme; use modules-off
#   CIO_FIREBASE_PODS    cocoapods only: more Firebase pods for the app target, space-separated (for example
#                        "FirebaseAnalytics FirebaseCrashlytics"), which must share one Firebase with `fcm`'s
#   CIO_PACKAGE_TARBALL  install this packed SDK instead of running `npm pack` on the checkout
#   CIO_HOST_PARENT      generate the host here and keep it, instead of in a temporary directory

set -euo pipefail
# CocoaPods needs a UTF-8 locale.
export LANG=en_US.UTF-8

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CioIosHost"
RN_VERSION="${RN_VERSION:-0.88.0}"
RN_CLI_VERSION="${RN_CLI_VERSION:-20.2.0}"
INTEGRATION="${CIO_IOS_INTEGRATION:-swiftpm}"
USE_FRAMEWORKS_MODE="${CIO_USE_FRAMEWORKS:-none}"
SECOND_APP_TARGET="${CIO_SECOND_APP_TARGET:-0}"
PUSH_PROVIDER="${CIO_PUSH_PROVIDER:-none}"
FIREBASE_PODS="${CIO_FIREBASE_PODS:-}"
if [[ -n "$FIREBASE_PODS" && "$INTEGRATION" != cocoapods ]]; then
  echo "error: CIO_FIREBASE_PODS needs CIO_IOS_INTEGRATION=cocoapods" >&2
  exit 2
fi
# Firebase as pods: the `fcm` subspec's FirebaseMessaging, and any CIO_FIREBASE_PODS.
firebase_pods=false
[[ "$INTEGRATION" == cocoapods && ( "$PUSH_PROVIDER" == fcm || -n "$FIREBASE_PODS" ) ]] && firebase_pods=true
# Firebase's Swift package on the app target: `fcm-core` on CocoaPods, as docs/move-fcm-to-firebase-13.md sets it up.
firebase_package=false
[[ "$INTEGRATION" == cocoapods && "$PUSH_PROVIDER" == fcm-core && -z "$FIREBASE_PODS" ]] && firebase_package=true
case "$INTEGRATION/$PUSH_PROVIDER" in
  */none | */apn | */fcm | cocoapods/fcm-core) ;;
  *)
    echo "error: unsupported CIO_PUSH_PROVIDER=$PUSH_PROVIDER for $INTEGRATION" >&2
    exit 2
    ;;
esac
case "$INTEGRATION/$USE_FRAMEWORKS_MODE" in
  swiftpm/none | cocoapods/none | cocoapods/static | cocoapods/dynamic) ;;
  *)
    echo "error: unsupported CIO_IOS_INTEGRATION=$INTEGRATION CIO_USE_FRAMEWORKS=$USE_FRAMEWORKS_MODE" >&2
    exit 2
    ;;
esac

mode="${1:-}"
case "$mode" in
  modules-off) modules_enabled=false ;;
  modules-on) modules_enabled=true ;;
  *)
    echo "usage: $0 <modules-off|modules-on>" >&2
    exit 2
    ;;
esac

if [[ -n "${CIO_HOST_PARENT:-}" ]]; then
  mkdir -p "$CIO_HOST_PARENT"
  host_parent="$(cd "$CIO_HOST_PARENT" && pwd)"
else
  host_parent="$(mktemp -d "${TMPDIR:-/tmp}/cio-rn-ios-host.XXXXXX")"
  trap 'rm -rf "$host_parent"' EXIT
fi
host="$host_parent/$APP_NAME"
if [[ -e "$host" ]]; then
  echo "error: $host already exists; pick an empty CIO_HOST_PARENT" >&2
  exit 2
fi

if [[ -n "${CIO_PACKAGE_TARBALL:-}" ]]; then
  package="$(cd "$(dirname "$CIO_PACKAGE_TARBALL")" && pwd)/$(basename "$CIO_PACKAGE_TARBALL")"
else
  cd "$REPO_ROOT"
  npm ci
  package="$host_parent/$(npm pack --silent --pack-destination "$host_parent" | tail -n 1)"
fi

cd "$host_parent"
npx --yes "@react-native-community/cli@$RN_CLI_VERSION" init "$APP_NAME" \
  --version "$RN_VERSION" \
  --skip-install \
  --skip-git-init \
  --install-pods false
cd "$host"
npm install
npm install "$package"

# An app that uses the SDK, so the Release bundle and the native link both include it.
cat > App.tsx <<'EOF'
import React, { useEffect } from 'react';
import { SafeAreaView, Text } from 'react-native';
import {
  CioLogLevel,
  CustomerIO,
  InlineInAppMessageView,
  NotificationInboxView,
} from 'customerio-reactnative';

export default function App() {
  useEffect(() => {
    CustomerIO.initialize({ cdpApiKey: 'template-host', logLevel: CioLogLevel.Debug });
  }, []);
  return (
    <SafeAreaView style={{ flex: 1 }}>
      <Text>Customer.io template host</Text>
      <InlineInAppMessageView elementId="template-host" />
      <NotificationInboxView style={{ flex: 1 }} />
    </SafeAreaView>
  );
}
EOF

if [[ "$INTEGRATION" == swiftpm ]]; then
  if [[ "$modules_enabled" == true ]]; then
    printf '\ncustomerio_location_enabled=true\ncustomerio_geofence_enabled=true\ncustomerio_live_activities_enabled=true\n' \
      >> android/gradle.properties
  fi
  if [[ "$PUSH_PROVIDER" != none ]]; then
    printf '\ncustomerio_push_provider=%s\n' "$PUSH_PROVIDER" >> android/gradle.properties
  fi
else
  printf '\ncustomerio_location_enabled=true\ncustomerio_geofence_enabled=true\n' >> android/gradle.properties
  if [[ "$modules_enabled" == true ]]; then
    ruby -e '
      podfile = "ios/Podfile"; text = File.read(podfile)
      globals = "$customerio_location_enabled = true\n$customerio_geofence_enabled = true\n$customerio_live_activities_enabled = true\n"
      text.sub!(/^(prepare_react_native_project!\n)/) { "#{$1}#{globals}" }
      File.write(podfile, text)'
  fi
fi

# The template's Gemfile brings CocoaPods: SwiftPM mode's --deintegrate runs it, and the CocoaPods path
# installs with it. Older templates (0.79) leave out nkf, which newer ones list: their xcodeproj pin loads kconv
# through CFPropertyList, and Ruby 3.4 moved kconv out of the default gems.
grep -q "gem 'nkf'" Gemfile || echo "gem 'nkf'" >> Gemfile
bundle install
if [[ "$INTEGRATION" == swiftpm ]]; then
  # What the migration guide tells customers to run.
  bundle exec node node_modules/react-native/scripts/setup-apple-spm.js add --deintegrate --yes
  node "$REPO_ROOT/scripts/test_react_native_ios_spm_autolinking.js" "$host"
  container=(-project "ios/$APP_NAME.xcodeproj")
else
  bundle exec ruby "$REPO_ROOT/scripts/add_ios_notification_service_extension.rb" "$host" "$APP_NAME"
  bundle exec ruby "$REPO_ROOT/scripts/add_ios_push_carousel_extension.rb" "$host" "$APP_NAME"
  if [[ "$SECOND_APP_TARGET" == 1 ]]; then
    bundle exec ruby "$REPO_ROOT/scripts/add_ios_second_app_target.rb" "$host" "$APP_NAME"
  fi
  if [[ "$PUSH_PROVIDER" != none ]]; then
    # The 7.x way: the push subspec, which combines with the Podfile globals.
    ruby -e '
      podfile = "ios/Podfile"; text = File.read(podfile)
      text.sub!(/^(  config = use_native_modules!)/) { "  pod %q(customerio-reactnative/#{ARGV[0]}), :path => %q(../node_modules/customerio-reactnative)\n#{$1}" }
      File.write(podfile, text)' "$PUSH_PROVIDER"
  fi
  if [[ -n "$FIREBASE_PODS" ]]; then
    # shellcheck disable=SC2086 # one argument per pod
    ruby -e '
      podfile = "ios/Podfile"; text = File.read(podfile)
      lines = ARGV.map { |name| "  pod %q(#{name})\n" }.join
      text.sub!(/^(  config = use_native_modules!)/) { "#{lines}#{$1}" }
      File.write(podfile, text)' $FIREBASE_PODS
  fi
  if [[ "$firebase_package" == true ]]; then
    # What the guide tells customers to do in Xcode: Firebase's package, Up to Next Major from 13.0.0, with
    # FirebaseMessaging on the app target. It needs neither frameworks nor the deployment-target helper.
    bundle exec ruby -rxcodeproj -e '
      project = Xcodeproj::Project.open(ARGV[0])
      target = project.targets.find { |t| t.name == ARGV[1] }
      package = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
      package.repositoryURL = "https://github.com/firebase/firebase-ios-sdk.git"
      package.requirement = { "kind" => "upToNextMajorVersion", "minimumVersion" => "13.0.0" }
      project.root_object.package_references << package
      product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
      product.package = package
      product.product_name = "FirebaseMessaging"
      target.package_product_dependencies << product
      build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
      build_file.product_ref = product
      target.frameworks_build_phase.files << build_file
      project.save' "ios/$APP_NAME.xcodeproj" "$APP_NAME"
  fi
  if [[ "$firebase_pods" == true ]]; then
    # Firebase's pods include PromisesObjC, whose resource bundle targets iOS 9, which Xcode 27 rejects: what the
    # deployment-target guide tells those apps (7.4.0 needed it on Xcode 27 as well).
    ruby -e '
      podfile = "ios/Podfile"; text = File.read(podfile)
      helper = File.join(ARGV[0], "ios", "cocoapods_deployment_target")
      text.sub!(/^(prepare_react_native_project!\n)/) { "#{$1}require #{helper.inspect}\n" }
      lines = text.lines
      start = lines.index { |l| l.include?("react_native_post_install(") }
      close = (start...lines.size).find { |i| lines[i] =~ /^\s*\)\s*$/ }
      call = %(    CustomerIO::CocoaPodsDeploymentTarget.normalize!(installer, minimum_ios_version: CustomerIO::CocoaPodsDeploymentTarget.maximum(min_ios_version_supported, "15.0"))\n)
      File.write(podfile, lines.insert(close + 1, call).join)' "$host/node_modules/customerio-reactnative"
  fi
  # React Native before 0.84 builds fmt from source by default, and Xcode 27 rejects fmt 11's consteval
  # checks in C++20 (React Native's own pods, with or without this SDK). Apps on those versions need the
  # same workaround, or React Native's prebuilt dependencies.
  if [[ "$(node -p "Number(require('react-native/package.json').version.split('.')[1])")" -lt 84 ]]; then
    ruby -e '
      podfile = "ios/Podfile"; text = File.read(podfile)
      fix = %(    installer.pods_project.targets.each { |t| t.build_configurations.each { |c| c.build_settings["CLANG_CXX_LANGUAGE_STANDARD"] = "c++17" } if t.name == "fmt" }\n)
      lines = text.lines
      start = lines.index { |l| l.include?("react_native_post_install(") }
      close = (start...lines.size).find { |i| lines[i] =~ /^\s*\)\s*$/ }
      File.write(podfile, lines.insert(close + 1, fix).join)'
  fi
  if [[ "$USE_FRAMEWORKS_MODE" == none ]]; then
    (cd ios && bundle exec pod install)
  else
    (cd ios && USE_FRAMEWORKS="$USE_FRAMEWORKS_MODE" bundle exec pod install)
  fi
  # The push products the provider asks for, and only those, in the app's pod (one target; the two-target
  # host has two scoped variants and checks their classes below instead).
  [[ "$SECOND_APP_TARGET" == 1 ]] || bundle exec ruby -rxcodeproj -e '
    expected = { "none" => %w[MessagingPush], "apn" => %w[MessagingPushAPN], "fcm" => %w[MessagingPushFCM CioFirebaseWrapper],
                 "fcm-core" => %w[MessagingPushFCM CioFirebaseWrapper] }.fetch(ARGV[0])
    push = %w[MessagingPush MessagingPushAPN MessagingPushFCM CioFirebaseWrapper FirebaseMessaging]
    targets = Dir["ios/Pods/*.xcodeproj"].flat_map { |path| Xcodeproj::Project.open(path).targets }
    target = targets.find { |t| t.name == "customerio-reactnative" } || abort("error: no customerio-reactnative target")
    linked = target.package_product_dependencies.map(&:product_name) & push
    abort("error: customerio-reactnative links #{linked.sort} for push provider #{ARGV[0]}, expected #{expected.sort}") unless linked.sort == expected.sort
    # `fcm` brings FirebaseMessaging as a pod, as in 7.x; nothing else adds it.
    pod = targets.any? { |t| t.name == "FirebaseMessaging" }
    wanted = ARGV[0] == "fcm" || ARGV[1].to_s.split.include?("FirebaseMessaging")
    abort("error: the FirebaseMessaging pod is #{pod ? "installed" : "missing"} for push provider #{ARGV[0]}") unless pod == wanted' \
    "$PUSH_PROVIDER" "$FIREBASE_PODS"
  container=(-workspace "ios/$APP_NAME.xcworkspace")
fi

# The app's own code reaches the push provider's modules, as the README's AppDelegate does: compile a call to
# its initializer (never run; the build doesn't start the app). The `fcm` subspec or Firebase's package also brings
# FirebaseMessaging.
if [[ "$PUSH_PROVIDER" != none ]]; then
  ruby -e '
    provider, integration, file, firebase_package = ARGV
    imports, call =
      if provider == "apn"
        [%w[CioMessagingPushAPN], "MessagingPushAPN.initialize(withConfig: MessagingPushConfigBuilder().build())"]
      else
        [%w[CioMessagingPushFCM CioFirebaseWrapper], "MessagingPushFCM.initialize(withConfig: MessagingPushConfigBuilder().build())"]
      end
    if (provider == "fcm" && integration == "cocoapods") || firebase_package == "true"
      imports += %w[FirebaseCore FirebaseMessaging]
      call = "FirebaseApp.configure()\n  #{call}"
    end
    text = imports.map { |m| "import #{m}\n" }.join + File.read(file)
    text << "\nprivate func customerIOPushProviderCompileCheck() {\n  #{call}\n}\n"
    File.write(file, text)' "$PUSH_PROVIDER" "$INTEGRATION" "ios/$APP_NAME/AppDelegate.swift" "$firebase_package"
fi

echo "Building $APP_NAME (React Native $RN_VERSION, $mode, $INTEGRATION, frameworks: $USE_FRAMEWORKS_MODE):"
derived_data="$host_parent/DerivedData"
scheme="$APP_NAME"
[[ "$SECOND_APP_TARGET" == 1 ]] && scheme="${APP_NAME}Both"
xcodebuild \
  "${container[@]}" \
  -scheme "$scheme" \
  -configuration Release \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$derived_data" \
  ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO \
  build

# The bridge's classes are found by name at runtime, so check the app binary has them: the
# TurboModule and Fabric glue always, and the optional modules' Swift classes only when on.
app="$derived_data/Build/Products/Release-iphonesimulator/$APP_NAME.app"
# With USE_FRAMEWORKS=dynamic the bridge is in its own framework instead of the app executable.
binaries=("$app/$APP_NAME")
[[ -f "$app/Frameworks/customerio_reactnative.framework/customerio_reactnative" ]] &&
  binaries+=("$app/Frameworks/customerio_reactnative.framework/customerio_reactnative")
# shellcheck disable=SC2016 # the $ in the symbol name is literal
classes="$(for binary in "${binaries[@]}"; do nm -U "$binary"; done | sed -n 's/.*_OBJC_CLASS_\$_\(.*\)$/\1/p' | sort -u)"
require_class() {
  grep -qx "$1" <<< "$classes" || { echo "error: $APP_NAME is missing the class $1" >&2; exit 1; }
}
for class in RCTNativeCustomerIO RCTNativeMessagingPush RCTInlineMessageNative RCTNotificationInboxViewNative; do
  require_class "$class"
done
if [[ "$SECOND_APP_TARGET" == 1 ]]; then
  # Each app gets its own variant of the pod: the first's location subspec, the second's live activities.
  require_class NativeCustomerIOLocation
  ! grep -qx NativeCustomerIOLiveActivities <<< "$classes" ||
    { echo "error: $APP_NAME links the second target's live activities variant" >&2; exit 1; }
  second="$derived_data/Build/Products/Release-iphonesimulator/${APP_NAME}Two.app/${APP_NAME}Two"
  second_classes="$(nm -U "$second" | sed -n 's/.*_OBJC_CLASS_\$_\(.*\)$/\1/p' | sort -u)"
  grep -qx NativeCustomerIOLiveActivities <<< "$second_classes" ||
    { echo "error: ${APP_NAME}Two is missing NativeCustomerIOLiveActivities" >&2; exit 1; }
  ! grep -qx NativeCustomerIOLocation <<< "$second_classes" ||
    { echo "error: ${APP_NAME}Two links the first target's location variant" >&2; exit 1; }
else
  for class in NativeCustomerIOLocation NativeCustomerIOGeofence NativeCustomerIOLiveActivities; do
    if [[ "$modules_enabled" == true ]]; then
      require_class "$class"
    elif grep -qx "$class" <<< "$classes"; then
      echo "error: $APP_NAME links $class although the module is off" >&2
      exit 1
    fi
  done
fi
# Only the chosen push provider's module is in the app, as with 7.x's subspecs.
defined_symbols="$(for binary in "${binaries[@]}"; do nm -U "$binary"; done)"
for module in CioMessagingPushAPN CioMessagingPushFCM; do
  case "$module/$PUSH_PROVIDER" in
    CioMessagingPushAPN/apn | CioMessagingPushFCM/fcm | CioMessagingPushFCM/fcm-core) wanted=1 ;;
    *) wanted=0 ;;
  esac
  # grep -c counts without stopping early; grep exits 1 on no match, hence `|| true`.
  count="$(grep -c "$module" <<< "$defined_symbols" || true)"
  if [[ "$wanted" == 1 && "$count" == 0 ]]; then
    echo "error: $APP_NAME doesn't link $module for push provider $PUSH_PROVIDER" >&2
    exit 1
  elif [[ "$wanted" == 0 && "$count" != 0 ]]; then
    echo "error: $APP_NAME links $module for push provider $PUSH_PROVIDER" >&2
    exit 1
  fi
done
# One copy of customerio-ios, and of Firebase when it comes as pods or as Firebase's package, across the executable
# and its frameworks: a second would mean it came in twice (a Swift package and a pod, or two frameworks).
all_binaries=("$app/$APP_NAME")
for framework in "$app"/Frameworks/*.framework; do
  [[ -d "$framework" ]] && all_binaries+=("$framework/$(basename "$framework" .framework)")
done
copies() {
  local n=0 binary
  for binary in "${all_binaries[@]}"; do
    [[ "$(nm -U "$binary" 2>/dev/null | grep -c "$1" || true)" != 0 ]] && n=$((n + 1))
  done
  echo "$n"
}
# shellcheck disable=SC2016 # the $ in the symbol name is literal
firebase_copies="$(copies '_OBJC_CLASS_\$_FIRApp$')"
sdk_copies="$(copies CioInternalCommon)"
[[ "$sdk_copies" == 1 ]] || { echo "error: $APP_NAME has $sdk_copies copies of customerio-ios" >&2; exit 1; }
expected_firebase=0
[[ "$firebase_pods" == true || "$firebase_package" == true ]] && expected_firebase=1
[[ "$firebase_copies" == "$expected_firebase" ]] ||
  { echo "error: $APP_NAME has $firebase_copies copies of Firebase, expected $expected_firebase" >&2; exit 1; }
# Customer.io's Firebase adapter looks up FirebaseMessaging's class by name at launch, which the build never checks.
# shellcheck disable=SC2016 # the $ in the symbol name is literal
messaging_copies="$(copies '_OBJC_CLASS_\$_FIRMessaging$')"
[[ "$messaging_copies" == "$expected_firebase" ]] ||
  { echo "error: $APP_NAME has $messaging_copies copies of FirebaseMessaging, expected $expected_firebase" >&2; exit 1; }
if [[ "$INTEGRATION" == cocoapods ]]; then
  # The rich push extension links MessagingPushAPN through customerio-reactnative-richpush, a static pod in
  # every linkage mode, so the push code is in the extension's own executable.
  extension="$app/PlugIns/NotificationService.appex/NotificationService"
  [[ -f "$extension" ]] || { echo "error: $APP_NAME doesn't embed NotificationService.appex" >&2; exit 1; }
  # grep -c reads all of nm's output; `grep -q` would stop early and fail the pipeline under pipefail.
  if [[ "$(nm -U "$extension" | grep -c 'CioMessagingPushAPN')" == 0 ]]; then
    echo "error: NotificationService doesn't link MessagingPushAPN" >&2
    exit 1
  fi
  # Without UserNotificationsUI linked, the push carousel extension crashes on launch, which the build doesn't show.
  carousel="$app/PlugIns/PushCarouselContentExtension.appex/PushCarouselContentExtension"
  if [[ "$(otool -L "$carousel" | grep -c UserNotificationsUI)" == 0 ]]; then
    echo "error: PushCarouselContentExtension doesn't link UserNotificationsUI" >&2
    exit 1
  fi
fi
firebase_version=none
if [[ "$firebase_package" == true ]]; then
  firebase_version="$(ruby -rjson -e '
    pin = JSON.parse(File.read(ARGV[0]))["pins"].find { |p| p["identity"] == "firebase-ios-sdk" }
    puts pin["state"]["version"]' "ios/$APP_NAME.xcworkspace/xcshareddata/swiftpm/Package.resolved")"
fi
echo "customerio-reactnative linked into $APP_NAME ($mode, $INTEGRATION, frameworks: $USE_FRAMEWORKS_MODE, push: $PUSH_PROVIDER, Firebase pods: ${FIREBASE_PODS:-none}, Firebase package: $firebase_version, second app target: $SECOND_APP_TARGET; customerio-ios x$sdk_copies, Firebase x$firebase_copies)"
