#!/usr/bin/env bash
# Checks the extension pin the README gives (customerio-ios Up to Next Major from the major version of
# package.json cioNativeiOSSdkVersion) keeps resolving when the SDK's own exact pin moves, the way Xcode
# resolves the SDK's package and an app extension's package reference as one graph.
#
# Builds a throwaway Swift package graph: a local package standing in for the SDK pins customerio-ios exactly,
# and a root package standing in for the extension requires the range. It resolves once at an older pin and
# once at package.json's pin with the extension requirement untouched, and checks an exact extension pin
# conflicts (why the README doesn't use one). Needs Swift and network access to GitHub.
#
# Usage: scripts/test_extension_pin_resolution.sh

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
URL="https://github.com/customerio/customerio-ios.git"
PIN="$(node -p "require('$REPO_ROOT/package.json').cioNativeiOSSdkVersion.replace(/^=\\s*/, '')")"
MAJOR="${PIN%%.*}"
EXTENSION_FROM="$MAJOR.0.0"
OLDER_PIN="5.3.1"

work="$(mktemp -d "${TMPDIR:-/tmp}/cio-extension-pin.XXXXXX")"
trap 'rm -rf "$work"' EXIT
# One clone cache for every scenario.
export SWIFTPM_CACHE_DIR="$work/cache"

# resolve <name> <sdk pin> <extension requirement, as Swift>
resolve() {
  local dir="$work/$1"
  mkdir -p "$dir/sdk/Sources/SDK" "$dir/extension/Sources/Extension"
  echo 'public let sdk = 1' > "$dir/sdk/Sources/SDK/SDK.swift"
  echo 'let extension = 1' > "$dir/extension/Sources/Extension/Extension.swift"
  cat > "$dir/sdk/Package.swift" <<EOF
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
  (cd "$dir/extension" && swift package resolve > "$dir/resolve.log" 2>&1)
}

resolved_version() {
  node -p "JSON.parse(require('fs').readFileSync('$work/$1/extension/Package.resolved', 'utf8')).pins.find((p) => p.identity === 'customerio-ios').state.version"
}

for sdk_pin in "$OLDER_PIN" "$PIN"; do
  name="range-$sdk_pin"
  if ! resolve "$name" "$sdk_pin" "from: \"$EXTENSION_FROM\""; then
    cat "$work/$name/resolve.log" >&2
    echo "error: an extension at Up to Next Major from $EXTENSION_FROM doesn't resolve with the SDK at $sdk_pin" >&2
    exit 1
  fi
  got="$(resolved_version "$name")"
  [[ "$got" == "$sdk_pin" ]] || { echo "error: resolved customerio-ios $got, expected the SDK's $sdk_pin" >&2; exit 1; }
  echo "ok: extension Up to Next Major from $EXTENSION_FROM + SDK exact $sdk_pin -> customerio-ios $got"
done

if [[ "$PIN" != "$OLDER_PIN" ]]; then
  if resolve exact-conflict "$PIN" "exact: \"$OLDER_PIN\""; then
    echo "error: an extension pinned exactly to $OLDER_PIN resolved with the SDK at $PIN; this check no longer shows why the README avoids exact pins" >&2
    exit 1
  fi
  echo "ok: an extension pinned exactly to $OLDER_PIN conflicts with the SDK at $PIN, as expected"
fi
