#!/usr/bin/env bash
# Checks the extensions' customerio-ios requirement keeps resolving when the SDK's own exact pin (package.json
# cioNativeiOSSdkVersion) moves, the way Xcode resolves the SDK's package and an app extension's package
# reference as one graph. The requirement is the one example/scripts/setup_ios_project.rb writes into the
# example's Xcode project for its extensions, which the README gives customers: Up to Next Major from the pin's
# major version.
#
# Runs the setup script on a throwaway copy of the example with an older SDK pin and reads the requirement from
# the project it generates. Then builds a throwaway Swift package graph: a local package standing in for the SDK
# pins customerio-ios exactly, and a root package standing in for the extension carries that requirement. It
# resolves at the older pin, then moves the SDK to package.json's pin and resolves again with the extension and
# its Package.resolved untouched, as an app updating the SDK would. It also checks an exact extension pin
# conflicts (why the README doesn't use one). Needs Swift, Ruby with the xcodeproj gem (example/Gemfile),
# Node.js and network access to GitHub.
#
# Usage: scripts/test_extension_pin_resolution.sh (from example/: bundle exec ../scripts/test_extension_pin_resolution.sh)

set -euo pipefail
# xcodeproj reads the project as UTF-8 only in a UTF-8 locale.
export LANG=en_US.UTF-8

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
URL="https://github.com/customerio/customerio-ios.git"
PIN="$(node -p "require('$REPO_ROOT/package.json').cioNativeiOSSdkVersion.replace(/^=\\s*/, '')")"
OLDER_PIN="5.3.1"

work="$(mktemp -d "${TMPDIR:-/tmp}/cio-extension-pin.XXXXXX")"
trap 'rm -rf "$work"' EXIT
# One clone cache for every scenario.
export SWIFTPM_CACHE_DIR="$work/cache"

# The example's requirement, from the project its setup script generates when the SDK pinned OLDER_PIN.
copy="$work/repo"
mkdir -p "$copy/example/scripts" "$copy/example/ios/SampleApp" "$copy/example/android"
cp "$REPO_ROOT/example/scripts/setup_ios_project.rb" "$copy/example/scripts/"
cp -R "$REPO_ROOT/example/ios/SampleApp.xcodeproj.tracked" "$copy/example/ios/"
cp "$REPO_ROOT/example/ios/SampleApp/GoogleService-Info_apn.plist" "$copy/example/ios/SampleApp/"
for target in SampleApp NotificationServiceExtension LiveActivityWidget PushCarouselContentExtension; do
  mkdir -p "$copy/example/ios/$target/BuildSettings"
  cp -R "$REPO_ROOT/example/ios/$target/BuildSettings/apn" "$copy/example/ios/$target/BuildSettings/"
done
cp "$REPO_ROOT/example/android/gradle.properties" "$copy/example/android/"
echo "{\"cioNativeiOSSdkVersion\": \"= $OLDER_PIN\"}" > "$copy/package.json"
ruby "$copy/example/scripts/setup_ios_project.rb" apn > "$work/setup.log"
requirement="$(ruby -rxcodeproj -rjson -e '
  project = Xcodeproj::Project.open(ARGV[0])
  package = project.root_object.package_references.find { |p| p.respond_to?(:repositoryURL) && p.repositoryURL == ARGV[1] }
  abort("error: the example project has no #{ARGV[1]} package") unless package
  puts JSON.generate(package.requirement)' "$copy/example/ios/SampleApp.xcodeproj" "$URL")"
EXTENSION_REQUIREMENT="$(node -e '
  const r = JSON.parse(process.argv[1]);
  const swift = {
    upToNextMajorVersion: () => `from: "${r.minimumVersion}"`,
    upToNextMinorVersion: () => `.upToNextMinor(from: "${r.minimumVersion}")`,
    exactVersion: () => `exact: "${r.version}"`,
    versionRange: () => `"${r.minimumVersion}"..<"${r.maximumVersion}"`,
  }[r.kind];
  if (!swift) throw new Error(`unknown requirement kind ${r.kind}`);
  process.stdout.write(swift());
' "$requirement")"

# sdk_manifest <graph dir> <sdk pin>
sdk_manifest() {
  cat > "$1/sdk/Package.swift" <<EOF
// swift-tools-version:5.9
import PackageDescription
let package = Package(
  name: "SDK",
  platforms: [.iOS(.v15)],
  products: [.library(name: "SDK", targets: ["SDK"])],
  dependencies: [.package(url: "$URL", exact: "$2")],
  targets: [.target(name: "SDK", dependencies: [.product(name: "DataPipelines", package: "customerio-ios")])]
)
EOF
}

# graph <name> <sdk pin> <extension requirement, as Swift>: writes the two packages.
graph() {
  local dir="$work/$1"
  mkdir -p "$dir/sdk/Sources/SDK" "$dir/extension/Sources/Extension"
  echo 'public let sdk = 1' > "$dir/sdk/Sources/SDK/SDK.swift"
  echo 'let extension = 1' > "$dir/extension/Sources/Extension/Extension.swift"
  sdk_manifest "$dir" "$2"
  cat > "$dir/extension/Package.swift" <<EOF
// swift-tools-version:5.9
import PackageDescription
let package = Package(
  name: "Extension",
  platforms: [.iOS(.v15)],
  dependencies: [.package(path: "../sdk"), .package(url: "$URL", $3)],
  targets: [.target(name: "Extension", dependencies: [
    .product(name: "SDK", package: "sdk"),
    .product(name: "MessagingPushAPN", package: "customerio-ios"),
  ])]
)
EOF
}

# resolve <name>: resolves the graph, keeping its Package.resolved from an earlier resolve.
resolve() {
  (cd "$work/$1/extension" && swift package resolve > "$work/$1/resolve.log" 2>&1)
}

resolved_version() {
  node -p "JSON.parse(require('fs').readFileSync('$work/$1/extension/Package.resolved', 'utf8')).pins.find((p) => p.identity === 'customerio-ios').state.version"
}

# expect_resolved <name> <sdk pin>
expect_resolved() {
  if ! resolve "$1"; then
    cat "$work/$1/resolve.log" >&2
    echo "error: an extension at $EXTENSION_REQUIREMENT doesn't resolve with the SDK at $2" >&2
    exit 1
  fi
  local got
  got="$(resolved_version "$1")"
  [[ "$got" == "$2" ]] || { echo "error: resolved customerio-ios $got, expected the SDK's $2" >&2; exit 1; }
  echo "ok: extension $EXTENSION_REQUIREMENT + SDK exact $2 -> customerio-ios $got"
}

graph update "$OLDER_PIN" "$EXTENSION_REQUIREMENT"
expect_resolved update "$OLDER_PIN"
# The SDK update: only the SDK's pin moves.
sdk_manifest "$work/update" "$PIN"
expect_resolved update "$PIN"

if [[ "$PIN" != "$OLDER_PIN" ]]; then
  graph exact-conflict "$PIN" "exact: \"$OLDER_PIN\""
  if resolve exact-conflict; then
    echo "error: an extension pinned exactly to $OLDER_PIN resolved with the SDK at $PIN; this check no longer shows why the README avoids exact pins" >&2
    exit 1
  fi
  echo "ok: an extension pinned exactly to $OLDER_PIN conflicts with the SDK at $PIN, as expected"
fi
