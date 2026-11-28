'use strict';

/**
 * React Native Swift Package Manager autolinking plugin for customerio-reactnative.
 *
 * React Native's SwiftPM mode (`npx react-native spm`, React Native 0.88+) calls this function every
 * time it regenerates the app's autolinking: on `spm add` and `spm update`, and from the Xcode build
 * phase that re-syncs when an input changes. package.json registers it under
 * `swiftpmConfig.autolinkingPlugin`.
 *
 * It writes this library's Package.swift under the app's `ios/build/generated/autolinking/` and
 * returns it to React Native, which links its product into the app. A generated manifest is used
 * instead of a checked-in one for three reasons:
 *
 * - The optional iOS modules (location, geofence, live activities) are switched on in the app's
 *   `android/gradle.properties`, the keys the Android build and the Flutter plugin read. Xcode caches
 *   a manifest by its text, so a checked-in manifest that read the file itself would keep building
 *   with the old switches. This manifest's text records the switches, and the file is returned as a
 *   watch path, so changing a switch re-syncs and Xcode re-reads the manifest.
 * - React Native passes the app root here. A checked-in manifest can only find the app by walking up
 *   from its own real location in node_modules, which is wrong in hoisted and monorepo installs.
 * - React Native passes how to depend on React (`context.react`), local or remote, so the manifest
 *   doesn't hardcode the layout of React Native's generated tree.
 */

const fs = require('fs');
const path = require('path');

const PACKAGE_NAME = 'customerio-reactnative';
const PACKAGE_ROOT = path.resolve(__dirname, '..');

// Swift module name the app imports (`import customerio_reactnative`); kept from the CocoaPods era.
const SWIFT_TARGET = 'customerio_reactnative';
// Objective-C protocols shared by the Swift and Objective-C++ targets (ios/bridge).
const BRIDGE_TARGET = 'CustomerIOReactNativeBridge';
// React Native TurboModule and Fabric glue (the .mm files in ios/wrappers).
const OBJC_TARGET = 'CustomerIOReactNativeObjC';

const CUSTOMERIO_IOS_URL = 'https://github.com/customerio/customerio-ios.git';
// SwiftPM names a remote package after the last path component of its URL.
const CUSTOMERIO_IOS_PACKAGE = 'customerio-ios';

// React Native 0.88 and later require iOS 15.1.
const CHANGED_MARKER = '.changed-during-build';
const IOS_DEPLOYMENT_TARGET = '15.1';

const MODULE_SWITCHES = {
  location: 'customerio_location_enabled',
  geofence: 'customerio_geofence_enabled',
  liveActivities: 'customerio_live_activities_enabled',
};

// customerio-ios products every app gets. The app picks APN or FCM in code; CioFirebaseWrapper finds
// FirebaseMessaging at runtime and declares no Firebase dependency, so APN apps get no Firebase.
const BASE_PRODUCTS = [
  'DataPipelines',
  'MessagingInApp',
  'MessagingInbox',
  'MessagingPushAPN',
  'MessagingPushFCM',
  'CioFirebaseWrapper',
];

/**
 * Parses a Java properties file, the format of gradle.properties: `key=value`, `key: value` or
 * `key value`, `#` and `!` comments, backslash line continuations and escapes.
 */
function parseProperties(text) {
  const properties = {};
  const lines = text.split(/\r\n|\r|\n/);
  let logical = '';
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    const piece = line.replace(/^[ \t\f]+/, '');
    if (
      logical === '' &&
      (piece === '' || piece.startsWith('#') || piece.startsWith('!'))
    ) {
      continue;
    }
    const trailingBackslashes = /\\*$/.exec(piece)[0].length;
    if (trailingBackslashes % 2 === 1) {
      logical += piece.slice(0, -1);
      if (i < lines.length - 1) {
        continue;
      }
    } else {
      logical += piece;
    }
    const match = /^((?:\\.|[^=:\s\\])*)[ \t\f]*[=:]?[ \t\f]*(.*)$/.exec(
      logical
    );
    logical = '';
    if (match == null) {
      continue;
    }
    // Java's escapes: \t \n \r \f, \uXXXX, and a backslash before any other character drops it.
    const unescape = (value) =>
      value.replace(/\\(u[0-9A-Fa-f]{4}|.)/g, (_, escape) =>
        escape.length === 5
          ? String.fromCharCode(parseInt(escape.slice(1), 16))
          : ({ t: '\t', n: '\n', r: '\r', f: '\f' }[escape] ?? escape)
      );
    properties[unescape(match[1])] = unescape(match[2]);
  }
  return properties;
}

/** Gradle's `String.toBoolean()`, which the Android build applies to the same keys. */
function isEnabled(value) {
  return (
    typeof value === 'string' &&
    ['true', 'y', '1'].includes(value.trim().toLowerCase())
  );
}

/**
 * The module switches for the app whose package.json is in `projectRoot`, read from its
 * `android/gradle.properties`. Geofence turns location on as well. A missing file means all off.
 */
function readModuleSwitches(projectRoot) {
  const file = path.join(projectRoot, 'android', 'gradle.properties');
  const properties = fs.existsSync(file)
    ? parseProperties(fs.readFileSync(file, 'utf8'))
    : {};
  const geofence = isEnabled(properties[MODULE_SWITCHES.geofence]);
  return {
    file,
    location: geofence || isEnabled(properties[MODULE_SWITCHES.location]),
    geofence,
    liveActivities: isEnabled(properties[MODULE_SWITCHES.liveActivities]),
  };
}

/**
 * The customerio-ios version, from package.json `cioNativeiOSSdkVersion`: the single pin for the
 * native iOS SDK. It is written as `= X.Y.Z`.
 */
function readNativeVersion(packageRoot) {
  const packageJson = JSON.parse(
    fs.readFileSync(path.join(packageRoot, 'package.json'), 'utf8')
  );
  const pin = packageJson.cioNativeiOSSdkVersion;
  const match =
    typeof pin === 'string'
      ? /^=\s*(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)$/.exec(pin.trim())
      : null;
  if (match == null) {
    throw new Error(
      `${PACKAGE_NAME}: package.json cioNativeiOSSdkVersion must be "= X.Y.Z", got ${JSON.stringify(pin)}.`
    );
  }
  return match[1];
}

/** Files under `dir` with one of `extensions`, as sorted POSIX paths relative to `dir`. */
function listSources(dir, extensions) {
  const found = [];
  const walk = (current) => {
    for (const entry of fs.readdirSync(current, { withFileTypes: true })) {
      const full = path.join(current, entry.name);
      if (entry.isDirectory()) {
        walk(full);
      } else if (extensions.includes(path.extname(entry.name))) {
        found.push(path.relative(dir, full).split(path.sep).join('/'));
      }
    }
  };
  walk(dir);
  return found.sort();
}

const quote = (value) => JSON.stringify(value);
const list = (items, indent) =>
  items.length === 0
    ? '[]'
    : `[\n${items.map((item) => `${indent}    ${item},`).join('\n')}\n${indent}]`;

/**
 * The React package declarations, from React Native's description of how to depend on React. Local
 * packages are written relative to the generated package, the way React Native writes its own
 * manifests: an absolute path can spell a folder differently from them (`/private/tmp` for `/tmp`),
 * and SwiftPM reports the two spellings as one package with conflicting identities.
 */
function reactPackageDeclarations(react, packageDir, codegenPackageDir) {
  const ref = react.packageRef;
  const relative = (target) =>
    path.relative(packageDir, target).split(path.sep).join('/');
  const declarations = [
    ref.url != null
      ? `.package(url: ${quote(ref.url)}, exact: ${quote(ref.version)})`
      : `.package(name: ${quote(ref.name)}, path: ${quote(relative(ref.path))})`,
  ];
  // ReactAppHeaders (the app's codegen output, including RNCustomerIOSpec) lives in the per-app
  // React-GeneratedCode package, which React Native doesn't describe. It sits next to the
  // autolinking output.
  if (
    react.products.some((product) => product.package === 'React-GeneratedCode')
  ) {
    declarations.push(
      `.package(name: "React-GeneratedCode", path: ${quote(relative(codegenPackageDir))})`
    );
  }
  return declarations;
}

/** The Package.swift text for one app's switches. */
function renderManifest({
  react,
  packageDir,
  codegenPackageDir,
  nativeVersion,
  switches,
  swiftSources,
  objcSources,
}) {
  const reactProducts = react.products.map(
    (product) =>
      `.product(name: ${quote(product.name)}, package: ${quote(product.package)})`
  );
  const cioProducts = [...BASE_PRODUCTS];
  const defines = [];
  if (switches.location) {
    cioProducts.push('Location');
    defines.push('CIO_LOCATION_ENABLED');
  }
  if (switches.geofence) {
    cioProducts.push('LocationGeofence');
    defines.push('CIO_GEOFENCE_ENABLED');
  }
  if (switches.liveActivities) {
    cioProducts.push(
      'LiveActivities',
      'LiveActivities_Attributes',
      'LiveActivities_Templates'
    );
    defines.push('CIO_LIVEACTIVITIES_ENABLED');
  }

  const swiftDependencies = [
    quote(BRIDGE_TARGET),
    ...reactProducts,
    ...cioProducts.map(
      (name) =>
        `.product(name: ${quote(name)}, package: ${quote(CUSTOMERIO_IOS_PACKAGE)})`
    ),
  ];
  const objcDependencies = [quote(BRIDGE_TARGET), ...reactProducts];
  const onOff = (value) => (value ? 'on' : 'off');

  return `// swift-tools-version: 6.0
// Generated by ${PACKAGE_NAME}/spm/autolinking-plugin.js on each React Native SwiftPM sync. Do not edit.
//
// Optional modules, from android/gradle.properties:
//   location: ${onOff(switches.location)}, geofence: ${onOff(switches.geofence)}, live activities: ${onOff(switches.liveActivities)}
// Change them there with ${MODULE_SWITCHES.location}, ${MODULE_SWITCHES.geofence} and
// ${MODULE_SWITCHES.liveActivities}.

import PackageDescription

let package = Package(
    name: ${quote(PACKAGE_NAME)},
    platforms: [.iOS(${quote(IOS_DEPLOYMENT_TARGET)})],
    products: [
        .library(name: ${quote(PACKAGE_NAME)}, targets: [${[BRIDGE_TARGET, SWIFT_TARGET, OBJC_TARGET].map(quote).join(', ')}]),
    ],
    dependencies: ${list(
      [
        ...reactPackageDeclarations(react, packageDir, codegenPackageDir),
        `.package(url: ${quote(CUSTOMERIO_IOS_URL)}, exact: ${quote(nativeVersion)})`,
      ],
      '    '
    )},
    targets: [
        .target(
            name: ${quote(BRIDGE_TARGET)},
            path: "bridge"
        ),
        .target(
            name: ${quote(SWIFT_TARGET)},
            dependencies: ${list(swiftDependencies, '            ')},
            path: "wrappers",
            sources: ${list(swiftSources.map(quote), '            ')},
            swiftSettings: ${list(
              defines.map((define) => `.define(${quote(define)})`),
              '            '
            )}
        ),
        .target(
            name: ${quote(OBJC_TARGET)},
            dependencies: ${list(objcDependencies, '            ')},
            // A folder of its own holding a link to ios/wrappers and the empty include/ SwiftPM
            // requires as a public headers directory (the glue has no public headers). SwiftPM
            // scans a target's whole folder for resources, so the folder holds nothing else.
            path: "objc",
            sources: ${list(
              objcSources.map((source) => quote(`wrappers/${source}`)),
              '            '
            )},
            publicHeadersPath: "include",
            cxxSettings: [
                // Match the prebuilt React.framework's C++ ABI, which Release builds with NDEBUG.
                .define("DEBUG", .when(configuration: .debug)),
                .define("NDEBUG", .when(configuration: .release)),
            ],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("UIKit"),
            ]
        ),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx20
)
`;
}

/**
 * Writes `content` to `file` unless it already holds it, so an unchanged manifest keeps its mtime.
 * Returns 'created', 'changed' or 'unchanged'.
 */
function writeIfChanged(file, content) {
  const existed = fs.existsSync(file);
  if (existed && fs.readFileSync(file, 'utf8') === content) {
    return 'unchanged';
  }
  fs.writeFileSync(file, content, 'utf8');
  return existed ? 'changed' : 'created';
}

/**
 * Points `link` at `target`, leaving a correct link untouched: Xcode holds the package root open, and
 * replacing a link it already resolved fails the build.
 */
function ensureSymlink(link, target) {
  try {
    if (fs.readlinkSync(link) === target) {
      return;
    }
  } catch {
    // Not a symlink yet.
  }
  fs.rmSync(link, { recursive: true, force: true });
  fs.symlinkSync(target, link, 'dir');
}

function customerioReactNativeSpmPlugin(
  context,
  { packageRoot = PACKAGE_ROOT, log = console.log, env = process.env } = {}
) {
  if (context.react == null) {
    throw new Error(
      `${PACKAGE_NAME}: React Native gave the SwiftPM plugin no React dependency, so the bridge cannot ` +
        'compile. Run `npx react-native spm update` to regenerate the React Native packages.'
    );
  }
  const realPackageRoot = fs.realpathSync(packageRoot);
  const switches = readModuleSwitches(context.projectRoot);
  const nativeVersion = readNativeVersion(realPackageRoot);
  const wrappersDir = path.join(realPackageRoot, 'ios', 'wrappers');

  const packageDir = path.join(context.outputDir, PACKAGE_NAME);
  fs.mkdirSync(packageDir, { recursive: true });
  // SwiftPM only compiles sources inside the package directory, so the package reaches this
  // library's native sources through links. They point at the two source folders, not the package
  // root, so tools that walk the app (TypeScript, Metro, Jest) don't find a second copy of the
  // package's JavaScript under ios/build. The Objective-C++ target gets a folder of its own (see
  // renderManifest).
  ensureSymlink(
    path.join(packageDir, 'bridge'),
    path.join(realPackageRoot, 'ios', 'bridge')
  );
  ensureSymlink(path.join(packageDir, 'wrappers'), wrappersDir);
  fs.mkdirSync(path.join(packageDir, 'objc', 'include'), { recursive: true });
  ensureSymlink(path.join(packageDir, 'objc', 'wrappers'), wrappersDir);

  const manifest = renderManifest({
    react: context.react,
    packageDir,
    codegenPackageDir: path.resolve(context.outputDir, '..', 'ios'),
    nativeVersion,
    switches,
    swiftSources: listSources(wrappersDir, ['.swift']),
    objcSources: listSources(wrappersDir, ['.m', '.mm']),
  });
  const written = writeIfChanged(
    path.join(packageDir, 'Package.swift'),
    manifest
  );

  const enabled = [
    switches.location && 'location',
    switches.geofence && 'geofence',
    switches.liveActivities && 'live activities',
  ].filter(Boolean);
  const modules = enabled.length > 0 ? enabled.join(', ') : 'none';
  log(
    `[${PACKAGE_NAME}] customerio-ios ${nativeVersion}; optional modules: ${modules} (from ${switches.file})`
  );
  // React Native runs this sync from the scheme's pre-action, after Xcode loaded the package graph,
  // so the build that changes the manifest compiles the old package, and Xcode caches that build's
  // workspace description (DerivedData's PIFCache) and keeps building the old package from it, even
  // after `spm update`. A pre-action can't fail the build, so leave a marker for the build phase
  // below, which fails this build and drops that cache.
  const marker = path.join(packageDir, CHANGED_MARKER);
  if (written === 'changed' && env.ACTION != null && env.ACTION !== '') {
    fs.writeFileSync(
      marker,
      `optional modules now: ${modules}; customerio-ios ${nativeVersion}\n`
    );
    log(
      `error: ${PACKAGE_NAME}: its Swift package changed during this build (optional modules now: ` +
        `${modules}; customerio-ios ${nativeVersion}). This build still uses the old package and will ` +
        'fail; build again.'
    );
  }

  return {
    // Relative to the autolinking package, for the same reason as the React paths above.
    packageDependencies: [{ name: PACKAGE_NAME, path: PACKAGE_NAME }],
    productDependencies: [{ name: PACKAGE_NAME, package: PACKAGE_NAME }],
    // React Native re-runs the sync when one of these changes. React Native 0.88 drops a path that
    // doesn't exist yet; 0.89 watches for it to appear.
    watchPaths: [
      switches.file,
      path.join(realPackageRoot, 'package.json'),
      path.join(realPackageRoot, 'ios'),
    ],
    // `spm add` and `spm update` add this to the app target.
    scriptPhases: [
      {
        id: `${PACKAGE_NAME}/package-changed`,
        name: '[Customer.io] Fail the build that changed the Swift package',
        position: 'beforeCompile',
        alwaysOutOfDate: true,
        // context.appRoot is the Xcode project's folder, the phase's $PROJECT_DIR.
        script: packageChangedScript(path.relative(context.appRoot, marker)),
      },
    ],
  };
}

/**
 * The script of the build phase that fails the build whose sync changed the package (the marker):
 * that build compiled the old package, and Xcode would keep reusing its cached workspace description
 * of it, which this removes so the next build reads the package graph again. A change made outside
 * Xcode (`spm update`) needs neither: Xcode reads it when the next build starts.
 */
function packageChangedScript(markerFromProjectDir) {
  return [
    `marker="$PROJECT_DIR/${markerFromProjectDir}"`,
    '[ -f "$marker" ] || exit 0',
    '/bin/rm -f "$marker"',
    '/bin/rm -rf "$OBJROOT/XCBuildData/PIFCache"',
    `echo "error: ${PACKAGE_NAME}: its Swift package changed during this build, which still compiled the old one. Build again: the next build uses the new package."`,
    'exit 1',
    '',
  ].join('\n');
}

module.exports = customerioReactNativeSpmPlugin;
module.exports.parseProperties = parseProperties;
module.exports.readModuleSwitches = readModuleSwitches;
module.exports.readNativeVersion = readNativeVersion;
