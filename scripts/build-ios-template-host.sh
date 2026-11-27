#!/usr/bin/env bash
# Builds a stock React Native template app that depends on this package, converted to React
# Native's Swift Package Manager mode the way the migration guide tells customers to, and checks the
# Release app links the bridge with the optional modules the mode asks for.
#
# Usage: scripts/build-ios-template-host.sh <modules-off|modules-on>
#   modules-off  build with the optional modules off (the default for a new app)
#   modules-on   turn on location, geofence and live activities in android/gradle.properties
#
# Environment:
#   RN_VERSION           React Native and template version to generate (default 0.88.0)
#   RN_CLI_VERSION       @react-native-community/cli version that runs `init` (default 20.2.0)
#   CIO_PACKAGE_TARBALL  install this packed SDK instead of running `npm pack` on the checkout
#   CIO_HOST_PARENT      generate the host here and keep it, instead of in a temporary directory

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="CioIosHost"
RN_VERSION="${RN_VERSION:-0.88.0}"
RN_CLI_VERSION="${RN_CLI_VERSION:-20.2.0}"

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

# What the migration guide tells customers to run. --deintegrate needs CocoaPods, which the
# template's Gemfile provides.
bundle install
bundle exec node node_modules/react-native/scripts/setup-apple-spm.js add --deintegrate --yes
node "$REPO_ROOT/scripts/test_react_native_ios_spm_autolinking.js" "$host"

echo "Building $APP_NAME (React Native $RN_VERSION, $mode):"
derived_data="$host_parent/DerivedData"
xcodebuild \
  -project "ios/$APP_NAME.xcodeproj" \
  -scheme "$APP_NAME" \
  -configuration Release \
  -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$derived_data" \
  ARCHS=arm64 \
  CODE_SIGNING_ALLOWED=NO \
  build

# The bridge's classes are found by name at runtime, so check the app binary has them: the
# TurboModule and Fabric glue always, and the optional modules' Swift classes only when on.
binary="$derived_data/Build/Products/Release-iphonesimulator/$APP_NAME.app/$APP_NAME"
# shellcheck disable=SC2016 # the $ in the symbol name is literal
classes="$(nm -U "$binary" | sed -n 's/.*_OBJC_CLASS_\$_\(.*\)$/\1/p' | sort -u)"
require_class() {
  grep -qx "$1" <<< "$classes" || { echo "error: $APP_NAME is missing the class $1" >&2; exit 1; }
}
for class in RCTNativeCustomerIO RCTNativeMessagingPush RCTInlineMessageNative RCTNotificationInboxViewNative; do
  require_class "$class"
done
for class in NativeCustomerIOLocation NativeCustomerIOGeofence NativeCustomerIOLiveActivities; do
  if [[ "$modules_enabled" == true ]]; then
    require_class "$class"
  elif grep -qx "$class" <<< "$classes"; then
    echo "error: $APP_NAME links $class although the module is off" >&2
    exit 1
  fi
done
echo "customerio-reactnative linked into $APP_NAME ($mode)"
