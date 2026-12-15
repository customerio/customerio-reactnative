#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FIXTURE_DIR="$REPO_ROOT/.maestro/fixtures/react-native-scene"
APP_NAME="CioRnSceneHost"
APP_ID="org.reactjs.native.example.CioRnSceneHost"

# How the host app is built, as customers' apps are:
# - E2E_IOS_INTEGRATION: swiftpm (default), React Native's Swift Package Manager mode; or cocoapods, `pod install`
#   with the 7.x subspecs in the Podfile and default linkage.
# - E2E_HOST_LIFECYCLE: scene (default), React Native 0.88 with a SceneDelegate; or appdelegate, React Native
#   0.84's AppDelegate-only template (CocoaPods only: Swift Package Manager mode needs 0.88). Run it on iOS 26
#   (E2E_IOS_RUNTIME_MAJOR=26): iOS 27 stops an app built with its SDK at launch unless it adopts scenes.
# - E2E_PUSH_PROVIDER: apn (default); or fcm (CocoaPods only), the `fcm` subspec with Firebase as pods.
integration="${E2E_IOS_INTEGRATION:-swiftpm}"
lifecycle="${E2E_HOST_LIFECYCLE:-scene}"
push_provider="${E2E_PUSH_PROVIDER:-apn}"
case "$integration/$lifecycle/$push_provider" in
  swiftpm/scene/apn | cocoapods/scene/apn | cocoapods/scene/fcm | cocoapods/appdelegate/apn | cocoapods/appdelegate/fcm) ;;
  *)
    echo "error: unsupported E2E_IOS_INTEGRATION=$integration E2E_HOST_LIFECYCLE=$lifecycle E2E_PUSH_PROVIDER=$push_provider" >&2
    exit 2
    ;;
esac
if [[ "$lifecycle" == scene ]]; then
  RN_CLI_VERSION="20.2.0"
  RN_TEMPLATE_VERSION="0.87.0"
  RN_VERSION="0.88.0"
  # React Native 0.88.0 requires react ^19.3.0; the 0.87.0 template pins 19.2.3.
  REACT_VERSION="19.3.0"
  # The acknowledged handler (setDeepLinkHandler) is for scene hosts; both modes run.
  routing_modes=(acknowledged linking)
else
  RN_CLI_VERSION="20.1.0"
  RN_TEMPLATE_VERSION="0.84.1"
  RN_VERSION="0.84.1"
  REACT_VERSION=""
  # AppDelegate-only hosts keep React Native Linking; the acknowledged handler and its declined flow don't apply.
  routing_modes=(linking)
fi
lane="$integration, $lifecycle host, $push_provider"
DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
if [[ "$DEVELOPER_DIR" == */CommandLineTools && -d /Applications/Xcode.app/Contents/Developer ]]; then
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
export DEVELOPER_DIR
export MAESTRO_CLI_NO_ANALYTICS=1
# CocoaPods needs a UTF-8 locale.
export LANG=en_US.UTF-8

for command in bundle jq maestro node npm npx python3 ruby xcodebuild xcrun; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "error: required command '$command' is not installed" >&2
    exit 2
  }
done

maestro_version="$(maestro --version | tr -d '\r')"
if [[ "$maestro_version" != '2.8.0' ]]; then
  echo "error: Maestro 2.8.0 is required; found '$maestro_version'" >&2
  exit 2
fi

# A Maestro call whose iOS driver dies can log the exception and never exit, which used to
# burn the rest of the step budget. The slowest passing call seen, the first prepare flow on a
# slow host (it also starts the driver), took just under 5 minutes.
maestro_timeout_seconds="${E2E_MAESTRO_TIMEOUT_SECONDS:-480}"
if [[ ! "$maestro_timeout_seconds" =~ ^[1-9][0-9]*$ ]]; then
  echo "error: E2E_MAESTRO_TIMEOUT_SECONDS must be a positive number of seconds; found '$maestro_timeout_seconds'" >&2
  exit 2
fi
maestro_timeout_status=124

runtime_major="${E2E_IOS_RUNTIME_MAJOR:-27}"
runtime_fragment=".iOS-${runtime_major}-"
simulator_devices="$(xcrun simctl list devices available -j)"
device_id="${E2E_DEVICE_ID:-}"
simulator_name="${E2E_SIMULATOR_NAME:-}"
if [[ -z "$device_id" && -n "$simulator_name" ]]; then
  device_id="$(jq -r --arg name "$simulator_name" --arg runtime "$runtime_fragment" \
    '[.devices | to_entries[] | select(.key | contains($runtime)) | .value[] | select(.name == $name)][0].udid // empty' \
    <<< "$simulator_devices")"
fi
if [[ -z "$device_id" && -z "$simulator_name" ]]; then
  device_id="$(jq -r --arg runtime "$runtime_fragment" \
    '[.devices | to_entries[] | select(.key | contains($runtime)) | .value[] | select(.state == "Booted") | select(.name | startswith("iPhone"))][0].udid // empty' \
    <<< "$simulator_devices")"
fi
if [[ -z "$device_id" && -z "$simulator_name" ]]; then
  # Runner images rename their simulators with each iPhone generation (the Xcode 27 GM image
  # replaced "iPhone 17 Pro" with "iPhone 18 Pro"), so pick the newest numbered Pro on the
  # runtime and fall back to any iPhone rather than pinning a model name.
  device_id="$(jq -r --arg runtime "$runtime_fragment" \
    '[.devices | to_entries[] | select(.key | contains($runtime)) | .value[] | select(.name | startswith("iPhone"))] as $iphones
    | ([$iphones[] | select(.name | test("^iPhone [0-9]+ Pro$"))] | sort_by(.name | capture("(?<n>[0-9]+)").n | tonumber) | last)
      // $iphones[0]
    | .udid // empty' \
    <<< "$simulator_devices")"
fi
if [[ -z "$device_id" ]]; then
  echo "error: no available ${simulator_name:-iPhone} simulator on iOS $runtime_major; set E2E_DEVICE_ID, E2E_SIMULATOR_NAME, or E2E_IOS_RUNTIME_MAJOR" >&2
  exit 2
fi
runtime_id="$(jq -r --arg id "$device_id" \
  '[.devices | to_entries[] | select(any(.value[]; .udid == $id))][0].key // empty' \
  <<< "$simulator_devices")"
if [[ "$runtime_id" != *"$runtime_fragment"* ]]; then
  echo "error: selected simulator runtime '$runtime_id' is not iOS $runtime_major" >&2
  exit 2
fi
echo "Using simulator $(jq -r --arg id "$device_id" \
  '[.devices[][] | select(.udid == $id)][0].name' <<< "$simulator_devices") ($device_id, $runtime_id)"
simulator_started_by_runner=false
created_host_parent=false
host_parent=""
package_dir=""
derived_data=""
flow_log=""
flow_pid=""
launch_watch_pid=""
watchdog_pid=""
watchdog_marker=""
boot_pid=""
installed_app=false
# Each log capture in cleanup() gets this long; a stalled simulator can't hold the job past it.
cleanup_log_seconds="${E2E_CLEANUP_LOG_SECONDS:-90}"
current_phase="setup"
enter_phase() {
  current_phase="$1"
  echo "==> phase: $current_phase"
}
# Runs a command with its output in a file and stops it after $1 seconds: TERM first, then KILL if it
# ignores TERM. A stalled simulator can hang `simctl spawn` indefinitely, and the diagnostics must not
# hang with it. Never fails, and never waits on a process that survives KILL.
run_bounded() {
  local limit="$1"
  local out="$2"
  local cmd_pid
  local deadline
  local grace
  shift 2

  "$@" > "$out" 2>&1 &
  cmd_pid=$!
  deadline=$((SECONDS + limit))
  while kill -0 "$cmd_pid" 2>/dev/null; do
    if ((SECONDS >= deadline)); then
      pkill -TERM -P "$cmd_pid" >/dev/null 2>&1 || true
      kill -TERM "$cmd_pid" >/dev/null 2>&1 || true
      grace=$((SECONDS + 2))
      while kill -0 "$cmd_pid" 2>/dev/null && ((SECONDS < grace)); do sleep 0.2; done
      if kill -0 "$cmd_pid" 2>/dev/null; then
        pkill -KILL -P "$cmd_pid" >/dev/null 2>&1 || true
        kill -KILL "$cmd_pid" >/dev/null 2>&1 || true
        sleep 0.5
        kill -0 "$cmd_pid" 2>/dev/null && return 0
      fi
      break
    fi
    sleep 0.2
  done
  wait "$cmd_pid" 2>/dev/null || true
}

cleanup() {
  local exit_code=$?
  set +e
  if [[ "$exit_code" -ne 0 && -n "${RUNNER_TEMP:-}" ]] && \
    xcrun simctl list devices booted -j | jq -e --arg id "$device_id" \
      'any(.devices[][]; .udid == $id and .state == "Booted")' >/dev/null; then
    run_bounded "$cleanup_log_seconds" "$RUNNER_TEMP/react-native-scene-maestro-device.log" \
      xcrun simctl spawn "$device_id" log show \
      --last 15m \
      --style compact \
      --predicate "process == '$APP_NAME'"
    # The app launch path: RunningBoard submits the app's job to the simulator's launchd_sim.
    # Maestro's per-flow log has no launchd_sim lines and stops when Maestro exits, so keep both
    # sides here. SpringBoard's XCTest lines are Maestro's hierarchy polls and drown the rest.
    run_bounded "$cleanup_log_seconds" "$RUNNER_TEMP/react-native-scene-maestro-launch-path.log" \
      xcrun simctl spawn "$device_id" log show \
      --last 15m \
      --style compact \
      --predicate 'process IN {"runningboardd", "launchd_sim", "SpringBoard", "testmanagerd"} AND NOT subsystem == "com.apple.dt.xctest"'
  fi
  if [[ -n "$launch_watch_pid" ]]; then
    kill "$launch_watch_pid" >/dev/null 2>&1 || true
    wait "$launch_watch_pid" 2>/dev/null || true
  fi
  if [[ -n "$flow_pid" ]]; then
    kill "$flow_pid" >/dev/null 2>&1 || true
    wait "$flow_pid" 2>/dev/null || true
  fi
  if [[ -n "$watchdog_pid" ]]; then
    kill "$watchdog_pid" >/dev/null 2>&1 || true
    wait "$watchdog_pid" 2>/dev/null || true
  fi
  if [[ -n "$watchdog_marker" ]]; then
    rm -f "$watchdog_marker"
  fi
  if [[ -n "$flow_log" ]]; then
    rm -f "$flow_log"
  fi
  if [[ -n "$boot_pid" ]]; then
    kill "$boot_pid" >/dev/null 2>&1 || true
    wait "$boot_pid" 2>/dev/null || true
  fi
  if [[ "$installed_app" == true ]]; then
    xcrun simctl terminate "$device_id" "$APP_ID" >/dev/null 2>&1 || true
    xcrun simctl uninstall "$device_id" "$APP_ID" >/dev/null 2>&1 || true
  fi
  if [[ "$simulator_started_by_runner" == true ]]; then
    xcrun simctl shutdown "$device_id" >/dev/null 2>&1 || true
  fi
  if [[ "$created_host_parent" == true && -n "$host_parent" && -d "$host_parent" ]]; then
    if ! find "$host_parent" -depth -delete; then
      echo "warning: could not completely remove temporary host $host_parent" >&2
    fi
  fi
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    {
      echo "## React Native notification routing ($lane)"
      echo
      if [[ "$exit_code" -eq 0 ]]; then
        echo '**Classification:** scene-routing-passed'
      else
        echo "**Classification:** ${current_phase}-failed"
      fi
      echo '**Scope:** simulator notification presentation, tap, ordinary warm and cold URLs, and exact acknowledged-handler and legacy-Linking destinations; no backend delivery or attribution claim'
    } >> "$GITHUB_STEP_SUMMARY"
  fi
  return "$exit_code"
}
trap cleanup EXIT

if ! jq -e --arg id "$device_id" \
  'any(.devices[][]; .udid == $id and .state == "Booted")' <<< "$simulator_devices" >/dev/null; then
  # Boot in the background so it overlaps the package, Swift package and compile phases, none of which
  # need the simulator; the app-install phase waits for it.
  xcrun simctl boot "$device_id" &
  boot_pid=$!
  echo "Booting $device_id in the background (pid $boot_pid)"
  simulator_started_by_runner=true
fi

if [[ -n "${CIO_E2E_HOST_PARENT:-}" ]]; then
  host_parent="$CIO_E2E_HOST_PARENT"
else
  host_parent="$(mktemp -d "${TMPDIR:-/tmp}/cio-rn-scene-e2e.XXXXXX")"
  created_host_parent=true
fi
host="$host_parent/$APP_NAME"
package_dir="$host_parent/package"
derived_data="$host_parent/derived-data"
mkdir -p "$package_dir"

# Stops Maestro process $1 once it has run for maestro_timeout_seconds.
start_maestro_watchdog() {
  local target_pid="$1"
  local label="$2"
  local deadline=$((SECONDS + maestro_timeout_seconds))

  watchdog_marker="$(mktemp "${TMPDIR:-/tmp}/cio-rn-maestro-timeout.XXXXXX")"
  (
    while kill -0 "$target_pid" 2>/dev/null; do
      if ((SECONDS >= deadline)); then
        echo "::error::Maestro did not finish $label within ${maestro_timeout_seconds}s; stopping it"
        echo timeout > "$watchdog_marker"
        kill -TERM "$target_pid" 2>/dev/null || true
        deadline=$((SECONDS + 10))
        while kill -0 "$target_pid" 2>/dev/null && ((SECONDS < deadline)); do
          sleep 1
        done
        kill -KILL "$target_pid" 2>/dev/null || true
        exit 0
      fi
      sleep 1
    done
  ) &
  watchdog_pid=$!
}

# Call once the watched Maestro process has exited; fails with maestro_timeout_status if the
# watchdog stopped it.
finish_maestro_watchdog() {
  local timed_out=false

  if [[ -n "$watchdog_pid" ]]; then
    wait "$watchdog_pid" 2>/dev/null || true
    watchdog_pid=""
  fi
  if [[ -s "$watchdog_marker" ]]; then
    timed_out=true
  fi
  rm -f "$watchdog_marker"
  watchdog_marker=""
  if [[ "$timed_out" == true ]]; then
    return "$maestro_timeout_status"
  fi
}

# XCTest reads an app's state (XCUIApplication.state) from the simulator's testmanagerd, which
# follows apps through RunningBoard. Each Maestro call starts a new XCTest session, but they all
# share one testmanagerd for the whole run. In two scheduled runs RunningBoard's updates stopped
# reaching it (SpringBoard's kept arriving) and stayed stopped across sessions: the app was on
# screen, Maestro found no foreground app ("No foreground app found returning springboard app
# hierarchy"), and the next prepare flow's 60s wait failed. So stop testmanagerd before each call;
# launchd starts a fresh one when the new driver connects.
restart_test_manager() {
  local label="$1"
  local pid

  pid="$(xcrun simctl spawn "$device_id" launchctl list | awk '$3 == "com.apple.testmanagerd" { print $1; exit }' || true)"
  if [[ -z "$pid" ]]; then
    # No row at all: a runtime that renamed the service would leave this fix doing nothing.
    echo "::warning::com.apple.testmanagerd is not in the simulator's launchctl list before $label; not restarted"
    return 0
  fi
  if [[ "$pid" == "-" ]]; then
    echo "testmanagerd not running before $label; launchd starts it on demand"
    return 0
  fi
  if xcrun simctl spawn "$device_id" launchctl stop com.apple.testmanagerd; then
    echo "Stopped testmanagerd (pid $pid) before $label"
  else
    echo "::warning::could not stop testmanagerd (pid $pid) before $label; Maestro reuses it"
  fi
}

# Runs Maestro under the watchdog; label names the phase in the timeout error.
run_maestro() {
  local label="$1"
  local status=0
  shift

  restart_test_manager "$label"
  maestro "$@" &
  flow_pid=$!
  start_maestro_watchdog "$flow_pid" "$label"
  wait "$flow_pid" || status=$?
  flow_pid=""
  finish_maestro_watchdog || status=$?
  return "$status"
}

# Diagnostics only; never changes the result. In scheduled run 48013704304 the cold tap reached
# RunningBoard ("Creating and launching job"), but the app's job never started for 70s
# (MBL-3031). Once Maestro reports the tap, wait launch_watch_seconds for the app to have a pid;
# if it has none, capture the launch path while Maestro is still waiting on the app:
# - launchctl list: whether launchd_sim has the app's job, and its pid or "-"
# - sample of runningboardd and launchd_sim: where each is blocked. Simulator processes are host
#   processes, so the host's sample reads them; `simctl spawn ... sample` cannot.
# Deadlines are elapsed seconds, and every simulator call is bounded, so a stalled simulator (the
# case this exists for) can't stretch the deadline. The watcher also stops when Maestro exits.
launch_watch_seconds="${E2E_LAUNCH_WATCH_SECONDS:-15}"
watch_app_launch() {
  local flow_log_path="$1"
  local out_dir="$2"
  local maestro_pid="$3"
  local tap_pattern='Tap on id: NotificationShortLookView.*COMPLETED'
  local started="$SECONDS"
  local probe
  local pid

  # Stop waiting once the Maestro call exits, so a flow that fails before the tap isn't held up.
  until grep -q "$tap_pattern" "$flow_log_path" 2>/dev/null; do
    kill -0 "$maestro_pid" 2>/dev/null || return 0
    ((SECONDS - started < 120)) || return 0
    sleep 0.5
  done

  probe="$(mktemp)"
  started="$SECONDS"
  while ((SECONDS - started < launch_watch_seconds)); do
    kill -0 "$maestro_pid" 2>/dev/null || { rm -f "$probe"; return 0; }
    run_bounded 3 "$probe" xcrun simctl spawn "$device_id" launchctl list
    if [[ -n "$(awk -v label="UIKitApplication:${APP_ID}[" 'index($3, label) == 1 && $1 != "-" { print; exit }' "$probe")" ]]; then
      # Running in time: nothing to capture. Running only after the threshold passed was still a stall.
      if ((SECONDS - started < launch_watch_seconds)); then
        rm -f "$probe"
        return 0
      fi
      break
    fi
    sleep 0.5
  done
  rm -f "$probe"
  kill -0 "$maestro_pid" 2>/dev/null || return 0

  mkdir -p "$out_dir"
  echo "::warning::$APP_ID had no pid within ${launch_watch_seconds}s of the notification tap; saving launch diagnostics to $out_dir"
  date -u '+%Y-%m-%dT%H:%M:%SZ' > "$out_dir/captured-at.txt"
  run_bounded 5 "$out_dir/launchctl-list.txt" xcrun simctl spawn "$device_id" launchctl list
  pid="$(awk '$3 == "com.apple.runningboardd" { print $1; exit }' "$out_dir/launchctl-list.txt" || true)"
  if [[ "$pid" =~ ^[0-9]+$ ]]; then
    run_bounded 10 /dev/null /usr/bin/sample "$pid" 3 -file "$out_dir/sample-runningboardd.txt"
  fi
  pid="$(pgrep -f "launchd_sim .*/Devices/$device_id/" | head -n 1 || true)"
  if [[ "$pid" =~ ^[0-9]+$ ]]; then
    run_bounded 10 /dev/null /usr/bin/sample "$pid" 3 -file "$out_dir/sample-launchd_sim.txt"
  fi
  run_bounded 30 "$out_dir/launch-path.log" xcrun simctl spawn "$device_id" log show --last 2m --style compact \
    --predicate 'process IN {"runningboardd", "launchd_sim", "SpringBoard", "testmanagerd"} AND NOT subsystem == "com.apple.dt.xctest"'
}

run_notification_flow() {
  local flow="$1"
  local payload="$2"
  local ready=false
  local status=0
  local flow_name="${flow##*/}"
  local maestro_args=(--device "$device_id" test "$flow")

  flow_name="${flow_name%.yaml}"
  if [[ -n "${RUNNER_TEMP:-}" ]]; then
    maestro_args=(
      --device "$device_id"
      test
      --debug-output "$RUNNER_TEMP/react-native-scene-maestro-$flow_name"
      --flatten-debug-output
      "$flow"
    )
  fi

  flow_log="$(mktemp "${TMPDIR:-/tmp}/cio-rn-maestro-flow.XXXXXX")"
  restart_test_manager "$current_phase $flow_name"
  maestro "${maestro_args[@]}" > >(tee "$flow_log") 2>&1 &
  flow_pid=$!
  start_maestro_watchdog "$flow_pid" "$current_phase $flow_name"

  for _ in {1..240}; do
    if grep -q 'Press Home key.*COMPLETED' "$flow_log"; then
      ready=true
      break
    fi
    if ! kill -0 "$flow_pid" >/dev/null 2>&1; then
      if wait "$flow_pid"; then
        echo "error: Maestro completed before reaching the Home screen" >&2
      else
        status=$?
        echo "error: Maestro exited before reaching the Home screen (status $status)" >&2
      fi
      flow_pid=""
      finish_maestro_watchdog || return "$?"
      return 1
    fi
    sleep 0.5
  done

  if [[ "$ready" != true ]]; then
    echo "error: Maestro did not reach the Home screen before notification injection" >&2
    return 1
  fi

  local push_output
  if ! push_output="$(xcrun simctl push "$device_id" "$APP_ID" "$payload" 2>&1)"; then
    printf '%s\n' "$push_output" >&2
    if grep -q 'UNErrorDomain.*2003\|Source is not authorized' <<< "$push_output"; then
      echo "error: simulator notification authorization was not granted; notification routing was not exercised" >&2
    else
      echo "error: simctl could not inject the notification fixture" >&2
    fi
    return 1
  fi
  printf '%s\n' "$push_output"
  watch_app_launch "$flow_log" \
    "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/react-native-scene-maestro-launch-stall-$current_phase-$flow_name" "$flow_pid" &
  launch_watch_pid=$!
  wait "$flow_pid" || status=$?
  flow_pid=""
  # The watcher stops with Maestro; this bounds it if a capture is still running.
  for _ in {1..120}; do
    kill -0 "$launch_watch_pid" 2>/dev/null || break
    sleep 0.5
  done
  kill "$launch_watch_pid" >/dev/null 2>&1 || true
  wait "$launch_watch_pid" 2>/dev/null || true
  launch_watch_pid=""
  finish_maestro_watchdog || return "$?"
  if [[ "$status" -ne 0 ]]; then
    return 1
  fi
  rm -f "$flow_log"
  flow_log=""
}

run_ordinary_url_flow() {
  local url="$1"
  local state="$2"
  local mode="$3"
  local ordinary_args=(
    --device "$device_id"
    test
    -e "EXPECTED_URL=$url"
    -e "ROUTING_MODE=$mode"
    .maestro/scene_url_open.yaml
  )

  xcrun simctl openurl "$device_id" "$url"
  if [[ -n "${RUNNER_TEMP:-}" ]]; then
    ordinary_args=(
      --device "$device_id"
      test
      --debug-output "$RUNNER_TEMP/react-native-scene-maestro-scene_url_open-$state"
      --flatten-debug-output
      -e "EXPECTED_URL=$url"
      -e "ROUTING_MODE=$mode"
      .maestro/scene_url_open.yaml
    )
  fi
  run_maestro "$current_phase" "${ordinary_args[@]}"
}

cd "$REPO_ROOT"
enter_phase package
npm ci
package_name="$(npm pack --silent --pack-destination "$package_dir" | tail -n 1)"

cd "$host_parent"
enter_phase generate
npx "@react-native-community/cli@$RN_CLI_VERSION" init "$APP_NAME" \
  --version "$RN_VERSION" \
  --template "@react-native-community/template@$RN_TEMPLATE_VERSION" \
  --skip-install
cd "$host"
if [[ -n "$REACT_VERSION" ]]; then
  npm pkg set \
    "dependencies.react=$REACT_VERSION" \
    "dependencies.react-native=$RN_VERSION" \
    "dependencies.@react-native/new-app-screen=$RN_VERSION"
  npm pkg set \
    "devDependencies.@react-native/babel-preset=$RN_VERSION" \
    "devDependencies.@react-native/eslint-config=$RN_VERSION" \
    "devDependencies.@react-native/jest-preset=$RN_VERSION" \
    "devDependencies.@react-native/metro-config=$RN_VERSION" \
    "devDependencies.@react-native/typescript-config=$RN_VERSION" \
    "devDependencies.react-test-renderer=$REACT_VERSION"
fi
enter_phase install
npm install "$package_dir/$package_name"

cp "$FIXTURE_DIR/App.tsx" App.tsx
plist="ios/$APP_NAME/Info.plist"
if [[ "$lifecycle" == scene ]]; then
  cp "$FIXTURE_DIR/AppDelegate.swift" "ios/$APP_NAME/AppDelegate.swift"
  cp "$FIXTURE_DIR/SceneDelegate.swift" "ios/$APP_NAME/SceneDelegate.swift"
  /usr/libexec/PlistBuddy -c 'Delete :UIApplicationSceneManifest' "$plist" >/dev/null 2>&1 || true
  /usr/libexec/PlistBuddy -c 'Add :UIApplicationSceneManifest dict' "$plist"
  /usr/libexec/PlistBuddy -c 'Add :UIApplicationSceneManifest:UISceneConfigurations dict' "$plist"
  /usr/libexec/PlistBuddy -c 'Add :UIApplicationSceneManifest:UISceneConfigurations:UIWindowSceneSessionRoleApplication array' "$plist"
  /usr/libexec/PlistBuddy -c 'Add :UIApplicationSceneManifest:UISceneConfigurations:UIWindowSceneSessionRoleApplication:0 dict' "$plist"
  /usr/libexec/PlistBuddy -c 'Add :UIApplicationSceneManifest:UISceneConfigurations:UIWindowSceneSessionRoleApplication:0:UISceneConfigurationName string Default Configuration' "$plist"
  # shellcheck disable=SC2016
  /usr/libexec/PlistBuddy -c 'Add :UIApplicationSceneManifest:UISceneConfigurations:UIWindowSceneSessionRoleApplication:0:UISceneDelegateClassName string $(PRODUCT_MODULE_NAME).SceneDelegate' "$plist"
else
  cp "$FIXTURE_DIR/AppDelegateOnly.swift" "ios/$APP_NAME/AppDelegate.swift"
fi
if [[ "$push_provider" == fcm ]]; then
  # The FCM app's setup, as the example app's: configure Firebase, then initialize Customer.io's FCM push.
  # Firebase reads the example's FCM app configuration; simctl's pushes don't go through FCM.
  ruby -i -pe '
    sub(/^import CioMessagingPushAPN$/, "import CioFirebaseWrapper\nimport CioMessagingPushFCM\nimport FirebaseCore")
    sub(/^(\s*)MessagingPushAPN\.initialize\(/) { "#{$1}FirebaseApp.configure()\n#{$1}MessagingPushFCM.initialize(" }
  ' "ios/$APP_NAME/AppDelegate.swift"
  cp "$REPO_ROOT/example/ios/SampleApp/GoogleService-Info_fcm.plist" "ios/$APP_NAME/GoogleService-Info.plist"
fi
/usr/libexec/PlistBuddy -c 'Add :CFBundleURLTypes array' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleURLTypes:0 dict' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleURLTypes:0:CFBundleURLSchemes array' "$plist"
/usr/libexec/PlistBuddy -c 'Add :CFBundleURLTypes:0:CFBundleURLSchemes:0 string cio-rn-scene-e2e' "$plist"

enter_phase native-dependencies
# The template's pinned CocoaPods (1.15) loads kconv through CFPropertyList, which Ruby 3.4 moved to the nkf gem;
# newer templates list it.
grep -q "gem 'nkf'" Gemfile || echo "gem 'nkf'" >> Gemfile
bundle install
bundle exec ruby "$FIXTURE_DIR/configure.rb" "ios/$APP_NAME.xcodeproj" "$APP_NAME" "$lifecycle" "$push_provider"
# App.tsx checks the live activity bridge, which the wrapper compiles only with live activities on (and the
# SceneDelegate fixture uses NativeLiveActivities); the AppDelegate fixture initializes the push provider.
if [[ "$integration" == swiftpm ]]; then
  printf '\ncustomerio_live_activities_enabled=true\ncustomerio_push_provider=%s\n' "$push_provider" >> android/gradle.properties
  # React Native's Swift Package Manager mode, as a customer converts a template app. --deintegrate strips
  # the template's CocoaPods setup, which is why this runs under the template's bundle.
  bundle exec node node_modules/react-native/scripts/setup-apple-spm.js add --deintegrate --yes
  container=(-project "ios/$APP_NAME.xcodeproj")
else
  # A 7.x Podfile: the subspecs in the app target, default linkage. Firebase's pods (`fcm`) need frameworks and,
  # with Xcode 27, the deployment-target helper, as the migration guide says.
  ruby -e '
    provider = ARGV[0]; podfile = "ios/Podfile"; text = File.read(podfile)
    path = ", :path => %q(../node_modules/customerio-reactnative)"
    pods = ["  pod %q(customerio-reactnative/#{provider})#{path}\n", "  pod %q(customerio-reactnative/liveactivities)#{path}\n"].join
    text.sub!(/^(  config = use_native_modules!)/) { "#{pods}#{$1}" } or abort("error: no use_native_modules! in the Podfile")
    if provider == "fcm"
      text.sub!(/^(prepare_react_native_project!\n)/) { "#{$1}require File.expand_path(%q(../node_modules/customerio-reactnative/ios/cocoapods_deployment_target), __dir__)\n" }
      lines = text.lines
      start = lines.index { |l| l.include?("react_native_post_install(") }
      close = (start...lines.size).find { |i| lines[i] =~ /^\s*\)\s*$/ }
      lines.insert(close + 1, %(    CustomerIO::CocoaPodsDeploymentTarget.normalize!(installer, minimum_ios_version: CustomerIO::CocoaPodsDeploymentTarget.maximum(min_ios_version_supported, "15.0"))\n))
      text = lines.join
    end
    File.write(podfile, text)' "$push_provider"
  if [[ "$push_provider" == fcm ]]; then
    (cd ios && USE_FRAMEWORKS=static bundle exec pod install)
  else
    (cd ios && bundle exec pod install)
  fi
  container=(-workspace "ios/$APP_NAME.xcworkspace")
fi

enter_phase compile
# Release builds every simulator architecture by default; the test only runs the destination's.
xcodebuild -quiet \
  "${container[@]}" \
  -scheme "$APP_NAME" \
  -configuration Release \
  -destination "platform=iOS Simulator,id=$device_id" \
  -derivedDataPath "$derived_data" \
  ONLY_ACTIVE_ARCH=YES \
  CODE_SIGNING_ALLOWED=NO \
  build

app_path="$derived_data/Build/Products/Release-iphonesimulator/$APP_NAME.app"
test -d "$app_path"
enter_phase boot
if [[ -n "$boot_pid" ]]; then
  if wait "$boot_pid"; then
    :
  else
    status=$?
    echo "error: simctl boot failed (status $status)" >&2
    exit "$status"
  fi
  boot_pid=""
fi
xcrun simctl bootstatus "$device_id" -b
enter_phase app-install
xcrun simctl uninstall "$device_id" "$APP_ID" >/dev/null 2>&1 || true
xcrun simctl install "$device_id" "$app_path"
installed_app=true

# Persistent notification banners, so a slow tap still finds the banner; why and how in set_persistent_banners.py.
enter_phase notification-settings
section_store="$(xcrun simctl list devices -j | jq -r --arg id "$device_id" \
  '[.devices[][] | select(.udid == $id)][0].dataPath')/Library/BulletinBoard/VersionedSectionInfo.plist"
notification_settings_log="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/react-native-scene-maestro-notification-settings.log"
for service in com.apple.SpringBoard com.apple.usernotificationsd; do
  xcrun simctl spawn "$device_id" launchctl stop "$service"
done
python3 "$REPO_ROOT/.maestro/set_persistent_banners.py" "$section_store" "$APP_ID" "$APP_NAME"
for service in com.apple.SpringBoard com.apple.usernotificationsd; do
  xcrun simctl spawn "$device_id" launchctl start "$service"
done
# Right after the write this reads back our own write, so it is a log baseline, not proof
# SpringBoard kept the record. The check after each prepare flow is the gate.
python3 "$REPO_ROOT/.maestro/set_persistent_banners.py" --check "$section_store" "$APP_ID" \
  | sed 's/^/after write: /' | tee "$notification_settings_log"
# Pre-approve the URL scheme so simctl openurl never shows SpringBoard's "Open in" prompt,
# like preApproveDeepLinkPromptAsync in Expo's apps/bare-expo/scripts/start-ios-e2e-test.ts.
xcrun simctl spawn "$device_id" defaults write com.apple.launchservices.schemeapproval \
  'com.apple.CoreSimulator.CoreSimulatorBridge-->cio-rn-scene-e2e' -string "$APP_ID"

cd "$REPO_ROOT"
for routing_mode in "${routing_modes[@]}"; do
  enter_phase "prepare-$routing_mode"
  prepare_args=(--device "$device_id" test -e "ROUTING_MODE=$routing_mode" .maestro/scene_push_prepare.yaml)
  if [[ -n "${RUNNER_TEMP:-}" ]]; then
    prepare_args=(
      --device "$device_id"
      test
      --debug-output "$RUNNER_TEMP/react-native-scene-maestro-scene_push_prepare-$routing_mode"
      --flatten-debug-output
      -e "ROUTING_MODE=$routing_mode"
      .maestro/scene_push_prepare.yaml
    )
  fi
  # The previous flow can leave the app running, and XCTest has hung terminating a live app
  # from Maestro's launchApp, so make launchApp start from a terminated app.
  xcrun simctl terminate "$device_id" "$APP_ID" >/dev/null 2>&1 || true
  run_maestro "$current_phase" "${prepare_args[@]}"
  enter_phase "notification-settings-$routing_mode"
  python3 .maestro/set_persistent_banners.py --check "$section_store" "$APP_ID" \
    | sed "s/^/after prepare-$routing_mode: /" | tee -a "$notification_settings_log"

  # Ordinary (non-Customer.io) URLs, once per host: in the first routing mode.
  if [[ "$routing_mode" == "${routing_modes[0]}" ]]; then
    enter_phase "ordinary-link-warm-$routing_mode"
    run_ordinary_url_flow 'cio-rn-scene-e2e://ordinary-warm' warm "$routing_mode"
    xcrun simctl terminate "$device_id" "$APP_ID"

    enter_phase "ordinary-link-cold-$routing_mode"
    run_ordinary_url_flow 'cio-rn-scene-e2e://ordinary-cold' cold "$routing_mode"
  fi
  xcrun simctl terminate "$device_id" "$APP_ID"

  enter_phase "routing-$routing_mode"
  run_notification_flow .maestro/scene_push_open.yaml .maestro/fixtures/customerio_scene_cold.apns
  run_notification_flow .maestro/scene_push_warm.yaml .maestro/fixtures/customerio_scene_warm.apns
  if [[ "$routing_mode" == acknowledged ]]; then
    run_notification_flow .maestro/scene_push_declined.yaml .maestro/fixtures/customerio_scene_declined.apns
  fi
done
