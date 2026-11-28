#!/usr/bin/env bash
# Builds a stock React Native template app that depends on this package, the way the README tells
# customers to install it on iOS, and checks the Release app links the bridge with the optional modules
# the mode asks for.
#
# Usage: scripts/build-ios-template-host.sh <modules-off|modules-on>
#   modules-off  build with the optional modules off (the default for a new app)
#   modules-on   turn on location, geofence and live activities in android/gradle.properties
#
# Environment:
#   RN_VERSION           React Native and template version to generate (default 0.88.0)
#   RN_CLI_VERSION       @react-native-community/cli version that runs `init` (default 20.2.0)
#   CIO_IOS_INTEGRATION  swiftpm (default): convert to React Native's Swift Package Manager mode;
#                        cocoapods: keep CocoaPods, add a rich push extension with
#                        customerio-reactnative-richpush/apn, and run `pod install`
#   CIO_USE_FRAMEWORKS   cocoapods only: none (default), static or dynamic, as USE_FRAMEWORKS
#   CIO_SECOND_APP_TARGET cocoapods only: 1 adds a second app target whose 7.x subspec differs from the
#                        first's (location vs liveactivities) and builds both in one scheme; use modules-off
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

if [[ "$modules_enabled" == true ]]; then
  printf '\ncustomerio_location_enabled=true\ncustomerio_geofence_enabled=true\ncustomerio_live_activities_enabled=true\n' \
    >> android/gradle.properties
fi

# The template's Gemfile brings CocoaPods: SwiftPM mode's --deintegrate runs it, and the CocoaPods path
# installs with it.
bundle install
if [[ "$INTEGRATION" == swiftpm ]]; then
  # What the migration guide tells customers to run.
  bundle exec node node_modules/react-native/scripts/setup-apple-spm.js add --deintegrate --yes
  node "$REPO_ROOT/scripts/test_react_native_ios_spm_autolinking.js" "$host"
  container=(-project "ios/$APP_NAME.xcodeproj")
else
  bundle exec ruby "$REPO_ROOT/scripts/add_ios_notification_service_extension.rb" "$host" "$APP_NAME"
  if [[ "$SECOND_APP_TARGET" == 1 ]]; then
    bundle exec ruby "$REPO_ROOT/scripts/add_ios_second_app_target.rb" "$host" "$APP_NAME"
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
  container=(-workspace "ios/$APP_NAME.xcworkspace")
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
fi
echo "customerio-reactnative linked into $APP_NAME ($mode, $INTEGRATION, frameworks: $USE_FRAMEWORKS_MODE, second app target: $SECOND_APP_TARGET)"
