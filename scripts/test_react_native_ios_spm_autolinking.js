// Checks that React Native's Swift Package Manager mode picks up this package in an app.
//
// Usage: node scripts/test_react_native_ios_spm_autolinking.js [app root]
// The app root defaults to example/. Run it after `npx react-native spm update` in that app, or after
// `npx expo prebuild` in an Expo app with `experiments.swiftPackageManager`.
//
// It checks what a broken setup would silently drop:
// - React Native's CLI config reports the iOS library (it only does for one with a podspec);
// - codegen registered every TurboModule and Fabric component from package.json codegenConfig;
// - the autolinking package links the plugin-generated package, whose customerio-ios pin and
//   optional modules match package.json and the app's android/gradle.properties;
// - the npm package ships what the plugin needs.

const { execFileSync } = require('child_process');
const fs = require('fs');
const path = require('path');

const repositoryRoot = path.resolve(__dirname, '..');
const appRoot = path.resolve(
  process.argv[2] ?? path.join(repositoryRoot, 'example')
);
const iosRoot = path.join(appRoot, 'ios');
const packageManifest = JSON.parse(
  fs.readFileSync(path.join(repositoryRoot, 'package.json'), 'utf8')
);
const packageName = packageManifest.name;
const plugin = require(
  path.join(repositoryRoot, 'spm', 'autolinking-plugin.js')
);
const failures = [];

function check(condition, message) {
  if (!condition) {
    failures.push(message);
  }
}

function read(relativePath) {
  const file = path.join(iosRoot, relativePath);
  check(
    fs.existsSync(file),
    `missing ${path.relative(appRoot, file)}; run \`npx react-native spm update\` first`
  );
  return fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : '';
}

// React Native's CLI config, or for an Expo app (no React Native CLI) the same config from Expo's
// autolinking, which is what Expo passes to React Native's SwiftPM setup.
const reactNativeCli = path.join(
  appRoot,
  'node_modules',
  '.bin',
  'react-native'
);
const hasReactNativeCli = (() => {
  try {
    require.resolve('@react-native-community/cli/package.json', {
      paths: [appRoot],
    });
    return true;
  } catch {
    return false;
  }
})();
const [configCommand, configArgs] = hasReactNativeCli
  ? [reactNativeCli, ['config']]
  : [
      process.execPath,
      [
        '--no-warnings',
        '--eval',
        "require('expo/bin/autolinking')",
        'expo-modules-autolinking',
        'react-native-config',
        '--json',
        '--platform',
        'ios',
      ],
    ];
const config = JSON.parse(
  execFileSync(configCommand, configArgs, {
    cwd: appRoot,
    encoding: 'utf8',
    maxBuffer: 32 * 1024 * 1024,
    timeout: 120_000,
  })
);
const podspecPath =
  config.dependencies[packageName]?.platforms?.ios?.podspecPath;
// React Native picks `<folder name>.podspec`, else the first podspec in the folder. Installed from npm the
// folder is node_modules/customerio-reactnative; a checkout under another name (a worktree) gets the rich
// push podspec, which SwiftPM mode accepts (it names the package from swiftpmConfig).
const packageFolder = podspecPath && path.basename(path.dirname(podspecPath));
check(
  podspecPath != null &&
    (path.basename(podspecPath) === `${packageName}.podspec` ||
      packageFolder !== packageName),
  `React Native's CLI config does not report ${packageName} for iOS (podspecPath: ${podspecPath})`
);

const { modulesProvider, componentProvider } =
  packageManifest.codegenConfig.ios;
const moduleProviders = read(
  'build/generated/ios/ReactCodegen/RCTModuleProviders.mm'
);
for (const [moduleName, className] of Object.entries(modulesProvider)) {
  check(
    moduleProviders.includes(`@"${moduleName}": @"${className}"`),
    `codegen did not register the TurboModule ${moduleName} -> ${className}`
  );
}
const componentProviders = read(
  'build/generated/ios/ReactCodegen/RCTThirdPartyComponentsProvider.mm'
);
for (const [componentName, className] of Object.entries(componentProvider)) {
  // React Native 0.88 writes `NSClassFromString(@"Class")`; 0.89 writes the class name string.
  check(
    componentProviders.includes(
      `@"${componentName}": NSClassFromString(@"${className}")`
    ) || componentProviders.includes(`@"${componentName}": @"${className}"`),
    `codegen did not register the Fabric component ${componentName} -> ${className}`
  );
}

const autolinking = read('build/generated/autolinking/Package.swift');
check(
  autolinking.includes(
    `.package(name: "${packageName}", path: "${packageName}")`
  ) &&
    autolinking.includes(
      `.product(name: "${packageName}", package: "${packageName}")`
    ),
  `the autolinking package does not link ${packageName}`
);

const manifest = read(
  `build/generated/autolinking/${packageName}/Package.swift`
);
const nativeVersion = plugin.readNativeVersion(repositoryRoot);
check(
  manifest.includes(
    `.package(url: "https://github.com/customerio/customerio-ios.git", exact: "${nativeVersion}")`
  ),
  `the generated package does not pin customerio-ios ${nativeVersion}`
);
const switches = plugin.readModuleSwitches(appRoot);
const pushProducts = {
  apn: ['MessagingPushAPN'],
  fcm: ['MessagingPushFCM', 'CioFirebaseWrapper'],
};
for (const product of [
  'MessagingPush',
  'MessagingPushAPN',
  'MessagingPushFCM',
  'CioFirebaseWrapper',
]) {
  const expected = (
    pushProducts[switches.pushProvider] ?? ['MessagingPush']
  ).includes(product);
  check(
    manifest.includes(
      `.product(name: "${product}", package: "customerio-ios")`
    ) === expected,
    `${product} should be ${expected ? 'linked' : 'left out'} for customerio_push_provider=${switches.pushProvider ?? '(unset)'}`
  );
}
for (const [enabled, define] of [
  [switches.location, 'CIO_LOCATION_ENABLED'],
  [switches.geofence, 'CIO_GEOFENCE_ENABLED'],
  [switches.liveActivities, 'CIO_LIVEACTIVITIES_ENABLED'],
]) {
  check(
    manifest.includes(`.define("${define}")`) === enabled,
    `${define} should be ${enabled ? 'on' : 'off'} to match android/gradle.properties`
  );
}

const [archive] = JSON.parse(
  execFileSync('npm', ['pack', '--dry-run', '--json', '--ignore-scripts'], {
    cwd: repositoryRoot,
    encoding: 'utf8',
    maxBuffer: 32 * 1024 * 1024,
    timeout: 120_000,
  })
);
const packaged = new Set(archive.files.map((file) => file.path));
for (const required of [
  `${packageName}.podspec`,
  `${packageName}-richpush.podspec`,
  'ios/cocoapods_swift_packages.rb',
  'ios/cocoapods_deployment_target.rb',
  'ios/richpush/CustomerIOReactNativeRichPush.m',
  packageManifest.swiftpmConfig.autolinkingPlugin.replace(/^\.\//, ''),
  'ios/bridge/CustomerIOReactNativeBridge.m',
  'ios/bridge/include/CustomerIOReactNativeBridge/CustomerIOReactNativeBridge.h',
  'ios/wrappers/NativeCustomerIO.swift',
  'ios/wrappers/NativeCustomerIO.mm',
]) {
  check(packaged.has(required), `the npm package is missing ${required}`);
}

if (failures.length > 0) {
  console.error(failures.map((failure) => `error: ${failure}`).join('\n'));
  process.exit(1);
}
console.log(
  `${packageName} is autolinked through React Native's SwiftPM mode in ${path.relative(repositoryRoot, appRoot) || '.'} ` +
    `(customerio-ios ${nativeVersion}; push ${switches.pushProvider ?? 'none'}; location ${switches.location}, geofence ${switches.geofence}, ` +
    `live activities ${switches.liveActivities}).`
);
