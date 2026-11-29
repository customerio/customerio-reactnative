import { afterEach, beforeEach, describe, expect, it } from '@jest/globals';
import { spawnSync } from 'child_process';
import fs from 'fs';
import os from 'os';
import path from 'path';

// The plugin is plain CommonJS because React Native `require`s it at sync time.
const plugin = require('../spm/autolinking-plugin');

const repoRoot = path.resolve(__dirname, '..');

const localReact = (appRoot: string) => ({
  packageRef: {
    name: 'ReactNative',
    path: path.join(appRoot, 'ios', 'build', 'xcframeworks'),
  },
  products: [
    { name: 'ReactHeaders', package: 'ReactNative' },
    { name: 'ReactNativeHeaders', package: 'ReactNative' },
    { name: 'ReactNativeDependenciesHeaders', package: 'ReactNative' },
    { name: 'ReactAppHeaders', package: 'React-GeneratedCode' },
  ],
});

describe('parseProperties', () => {
  it('reads the separators and comments gradle.properties allows', () => {
    const properties = plugin.parseProperties(
      [
        '# comment',
        '! also a comment',
        'a=1',
        'b: 2',
        'c 3',
        '  d = four  ',
        'e=line \\',
        '   continued',
        'f\\=g=escaped',
        'h=tr\\u0075e\\tx',
        '',
      ].join('\r\n')
    );
    expect(properties).toEqual({
      'a': '1',
      'b': '2',
      'c': '3',
      'd': 'four  ',
      'e': 'line continued',
      'f=g': 'escaped',
      'h': 'true\tx',
    });
  });
});

describe('readModuleSwitches', () => {
  let projectRoot: string;

  beforeEach(() => {
    projectRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'cio-spm-switches-'));
    fs.mkdirSync(path.join(projectRoot, 'android'));
  });

  afterEach(() => {
    fs.rmSync(projectRoot, { recursive: true, force: true });
  });

  const writeProperties = (text: string) =>
    fs.writeFileSync(
      path.join(projectRoot, 'android', 'gradle.properties'),
      text
    );

  it('is all off without a gradle.properties', () => {
    fs.rmSync(path.join(projectRoot, 'android'), { recursive: true });
    expect(plugin.readModuleSwitches(projectRoot)).toMatchObject({
      location: false,
      geofence: false,
      liveActivities: false,
    });
  });

  it('reads each switch with Gradle boolean rules', () => {
    writeProperties(
      [
        'customerio_location_enabled=TRUE',
        'customerio_geofence_enabled=false',
        'customerio_live_activities_enabled= y ',
      ].join('\n')
    );
    expect(plugin.readModuleSwitches(projectRoot)).toMatchObject({
      location: true,
      geofence: false,
      liveActivities: true,
    });
  });

  it('turns location on with geofence', () => {
    writeProperties(
      'customerio_geofence_enabled=1\ncustomerio_location_enabled=false\n'
    );
    expect(plugin.readModuleSwitches(projectRoot)).toMatchObject({
      location: true,
      geofence: true,
    });
  });

  it('reads the app root it is given, not the working directory', () => {
    writeProperties('customerio_location_enabled=true\n');
    const previous = process.cwd();
    process.chdir(os.tmpdir());
    try {
      expect(plugin.readModuleSwitches(projectRoot).location).toBe(true);
    } finally {
      process.chdir(previous);
    }
  });
});

describe('readNativeVersion', () => {
  it('reads the pin from this package.json', () => {
    const pin = require('../package.json').cioNativeiOSSdkVersion;
    expect(plugin.readNativeVersion(repoRoot)).toBe(pin.replace(/^=\s*/, ''));
  });

  it('rejects a pin that is not an exact version', () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'cio-spm-version-'));
    try {
      fs.writeFileSync(
        path.join(root, 'package.json'),
        JSON.stringify({ cioNativeiOSSdkVersion: '~> 5.3' })
      );
      expect(() => plugin.readNativeVersion(root)).toThrow('= X.Y.Z');
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  });
});

describe('plugin', () => {
  let appRoot: string;
  let outputDir: string;
  const logs: string[] = [];

  const run = (
    react: unknown = localReact(appRoot),
    env: Record<string, string> = {}
  ) =>
    plugin(
      {
        projectRoot: appRoot,
        appRoot: path.join(appRoot, 'ios'),
        outputDir,
        react,
      },
      {
        packageRoot: repoRoot,
        log: (line: string) => logs.push(line),
        env,
      }
    );
  const manifestPath = () =>
    path.join(outputDir, 'customerio-reactnative', 'Package.swift');
  const manifest = () => fs.readFileSync(manifestPath(), 'utf8');
  const setProperties = (text: string) =>
    fs.writeFileSync(path.join(appRoot, 'android', 'gradle.properties'), text);

  beforeEach(() => {
    appRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'cio-spm-app-'));
    fs.mkdirSync(path.join(appRoot, 'android'));
    outputDir = path.join(appRoot, 'ios', 'build', 'generated', 'autolinking');
    fs.mkdirSync(outputDir, { recursive: true });
    logs.length = 0;
  });

  afterEach(() => {
    fs.rmSync(appRoot, { recursive: true, force: true });
  });

  it('returns the generated package for React Native to link', () => {
    const result = run();
    const packageDir = path.join(outputDir, 'customerio-reactnative');
    expect(result.packageDependencies).toEqual([
      { name: 'customerio-reactnative', path: 'customerio-reactnative' },
    ]);
    expect(result.productDependencies).toEqual([
      { name: 'customerio-reactnative', package: 'customerio-reactnative' },
    ]);
    expect(result.watchPaths).toContain(
      path.join(appRoot, 'android', 'gradle.properties')
    );
    // Links reach the native sources only, never the package's JavaScript.
    expect(fs.readdirSync(packageDir).sort()).toEqual([
      'Package.swift',
      'bridge',
      'objc',
      'wrappers',
    ]);
    expect(fs.realpathSync(path.join(packageDir, 'bridge'))).toBe(
      fs.realpathSync(path.join(repoRoot, 'ios', 'bridge'))
    );
    expect(fs.realpathSync(path.join(packageDir, 'wrappers'))).toBe(
      fs.realpathSync(path.join(repoRoot, 'ios', 'wrappers'))
    );
    // The Objective-C++ target's folder reaches only the bridge sources.
    expect(fs.realpathSync(path.join(packageDir, 'objc', 'wrappers'))).toBe(
      fs.realpathSync(path.join(repoRoot, 'ios', 'wrappers'))
    );
    expect(fs.readdirSync(path.join(packageDir, 'objc')).sort()).toEqual([
      'include',
      'wrappers',
    ]);
  });

  it('pins customerio-ios to package.json and links the base products and MessagingPush without a push provider', () => {
    run();
    const version = plugin.readNativeVersion(repoRoot);
    const text = manifest();
    expect(text).toContain(
      `.package(url: "https://github.com/customerio/customerio-ios.git", exact: "${version}")`
    );
    for (const product of [
      'DataPipelines',
      'MessagingInApp',
      'MessagingInbox',
      'MessagingPush',
    ]) {
      expect(text).toContain(
        `.product(name: "${product}", package: "customerio-ios")`
      );
    }
    for (const product of [
      'MessagingPushAPN',
      'MessagingPushFCM',
      'CioFirebaseWrapper',
    ]) {
      expect(text).not.toContain(`.product(name: "${product}"`);
    }
    expect(text).toContain(
      '.package(name: "ReactNative", path: "../../../xcframeworks")'
    );
    expect(text).toContain(
      '.package(name: "React-GeneratedCode", path: "../../ios")'
    );
  });

  it('leaves the optional modules out by default', () => {
    run();
    const text = manifest();
    for (const product of [
      'Location',
      'LocationGeofence',
      'LiveActivities',
      'LiveActivities_Templates',
    ]) {
      expect(text).not.toContain(`.product(name: "${product}",`);
    }
    expect(text).not.toContain('.define("CIO_');
  });

  it('links each optional module and its define when switched on', () => {
    setProperties(
      'customerio_geofence_enabled=true\ncustomerio_live_activities_enabled=true\n'
    );
    run();
    const text = manifest();
    for (const product of [
      'Location',
      'LocationGeofence',
      'LiveActivities',
      'LiveActivities_Attributes',
      'LiveActivities_Templates',
    ]) {
      expect(text).toContain(
        `.product(name: "${product}", package: "customerio-ios")`
      );
    }
    for (const define of [
      'CIO_LOCATION_ENABLED',
      'CIO_GEOFENCE_ENABLED',
      'CIO_LIVEACTIVITIES_ENABLED',
    ]) {
      expect(text).toContain(`.define("${define}")`);
    }
    expect(logs.join('\n')).toContain('location, geofence, live activities');
  });

  it('links the push provider customerio_push_provider names', () => {
    const products = () =>
      [
        'MessagingPush',
        'MessagingPushAPN',
        'MessagingPushFCM',
        'CioFirebaseWrapper',
      ].filter((product) =>
        manifest().includes(
          `.product(name: "${product}", package: "customerio-ios")`
        )
      );
    setProperties('customerio_push_provider=apn\n');
    run();
    expect(products()).toEqual(['MessagingPushAPN']);
    setProperties('customerio_push_provider = FCM \n');
    run();
    expect(products()).toEqual(['MessagingPushFCM', 'CioFirebaseWrapper']);
    expect(manifest()).not.toContain('firebase-ios-sdk'); // FCM apps add Firebase themselves.
    for (const value of ['fcm-core', 'constructor']) {
      setProperties(`customerio_push_provider=${value}\n`);
      expect(() => run()).toThrow(
        new RegExp(`customerio_push_provider=${value} .* isn't a push provider`)
      );
    }
  });

  it('rewrites the manifest only when a switch changes', () => {
    run();
    const first = fs.statSync(manifestPath());
    run();
    expect(fs.statSync(manifestPath()).mtimeMs).toBe(first.mtimeMs);

    setProperties('customerio_location_enabled=true\n');
    run();
    expect(manifest()).toContain('location: on, geofence: off');
  });

  it('reports an error in the Xcode build that changes the manifest, and only that build', () => {
    const errors = () => logs.filter((line) => line.startsWith('error:'));
    const xcode = { ACTION: 'build' };

    run(undefined, xcode);
    expect(errors()).toEqual([]); // First sync creates the manifest.

    setProperties('customerio_location_enabled=true\n');
    run(undefined, xcode);
    expect(errors()).toHaveLength(1);
    expect(errors()[0]).toContain('optional modules now: location');
    expect(errors()[0]).toContain('build again');

    run(undefined, xcode);
    expect(errors()).toHaveLength(1); // Unchanged now.

    setProperties('customerio_location_enabled=false\n');
    run(); // `spm update` from a terminal: no Xcode build to fail.
    expect(errors()).toHaveLength(1);
  });

  it("fails the Xcode build that changes the package and drops Xcode's cached workspace description", () => {
    const marker = path.join(
      outputDir,
      'customerio-reactnative',
      '.changed-during-build'
    );
    const objroot = path.join(
      appRoot,
      'DerivedData',
      'Build',
      'Intermediates.noindex'
    );
    const pifCache = path.join(objroot, 'XCBuildData', 'PIFCache');
    const xcode = { ACTION: 'build', OBJROOT: objroot };

    const result = run(undefined, xcode) as {
      scriptPhases: Array<Record<string, unknown>>;
    };
    expect(fs.existsSync(marker)).toBe(false); // First sync creates the manifest.
    const [phase] = result.scriptPhases;
    expect(phase).toMatchObject({
      position: 'beforeCompile',
      alwaysOutOfDate: true,
    });
    // The phase reaches the marker through $PROJECT_DIR (React Native's context.appRoot).
    const runPhase = () => {
      fs.mkdirSync(pifCache, { recursive: true });
      return spawnSync('/bin/bash', ['-c', phase.script as string], {
        env: { PROJECT_DIR: path.join(appRoot, 'ios'), OBJROOT: objroot },
        encoding: 'utf8',
      });
    };
    expect(runPhase().status).toBe(0);

    setProperties('customerio_geofence_enabled=true\n');
    run(undefined, xcode);
    expect(fs.existsSync(marker)).toBe(true);
    const stale = runPhase();
    expect(stale.status).toBe(1);
    expect(stale.stdout).toContain('error: customerio-reactnative');
    expect(fs.existsSync(pifCache)).toBe(false);
    expect(fs.existsSync(marker)).toBe(false);
    expect(runPhase().status).toBe(0);

    // `spm update` from a terminal, before Xcode loads the workspace: nothing to fail.
    setProperties('customerio_geofence_enabled=false\n');
    run();
    expect(fs.existsSync(marker)).toBe(false);
    expect(runPhase().status).toBe(0);
  });

  it('fails the build whose sync changed the package, not another build running alongside it', () => {
    const result = run() as { scriptPhases: Array<{ script: string }> };
    const marker = path.join(
      outputDir,
      'customerio-reactnative',
      '.changed-during-build'
    );
    const runPhase = (objroot: string) =>
      spawnSync('/bin/bash', ['-c', result.scriptPhases[0]!.script], {
        env: { PROJECT_DIR: path.join(appRoot, 'ios'), OBJROOT: objroot },
        encoding: 'utf8',
      }).status;
    const first = path.join(appRoot, 'DerivedData-1');
    const second = path.join(appRoot, 'DerivedData-2');
    fs.mkdirSync(first);
    fs.mkdirSync(second);

    setProperties('customerio_push_provider=fcm\n');
    run(undefined, { ACTION: 'build', OBJROOT: first });
    expect(runPhase(second)).toBe(0);
    expect(fs.existsSync(marker)).toBe(true);
    // The same folder spelled through a symlink (/tmp and /private/tmp on macOS) is the same build.
    const firstLink = path.join(appRoot, 'DerivedData-1-link');
    fs.symlinkSync(first, firstLink);
    expect(runPhase(firstLink)).toBe(1);
    expect(fs.existsSync(marker)).toBe(false);
  });

  it('fails builds while a switch is invalid, instead of building the last good package', () => {
    const result = run() as { scriptPhases: Array<{ script: string }> };
    const runPhase = () =>
      spawnSync('/bin/bash', ['-c', result.scriptPhases[0]!.script], {
        env: { PROJECT_DIR: path.join(appRoot, 'ios'), OBJROOT: appRoot },
        encoding: 'utf8',
      });

    setProperties('customerio_push_provider=apns\n');
    expect(() => run(undefined, { ACTION: 'build' })).toThrow(
      /isn't a push provider/
    );
    const failed = runPhase();
    expect(failed.status).toBe(1);
    expect(failed.stdout).toMatch(
      /^error: customerio-reactnative: customerio_push_provider=apns .* isn't a push provider/
    );
    expect(runPhase().status).toBe(1); // Until a sync reads the switches again.

    setProperties('customerio_push_provider=apn\n');
    run();
    expect(runPhase().status).toBe(0);
  });

  it('lets `spm update` clear the cache a stopped build left, so the next build needs no second try', () => {
    const marker = path.join(
      outputDir,
      'customerio-reactnative',
      '.changed-during-build'
    );
    const objroot = path.join(appRoot, 'DerivedData', 'Intermediates.noindex');
    const pifCache = path.join(objroot, 'XCBuildData', 'PIFCache');
    run();

    // A build changes the package, then stops before the build phase runs.
    setProperties('customerio_location_enabled=true\n');
    run(undefined, { ACTION: 'build', OBJROOT: objroot });
    fs.mkdirSync(pifCache, { recursive: true });
    expect(fs.existsSync(marker)).toBe(true);

    run(); // `spm update`
    expect(fs.existsSync(pifCache)).toBe(false);
    expect(fs.existsSync(marker)).toBe(false);

    // Without a recorded cache folder, the marker stays for the build phase.
    setProperties('customerio_location_enabled=false\n');
    run(undefined, { ACTION: 'build' });
    run();
    expect(fs.existsSync(marker)).toBe(true);
  });

  it('compiles every Swift file in one target and every Objective-C++ file in another', () => {
    run();
    const text = manifest();
    const wrappers = path.join(repoRoot, 'ios', 'wrappers');
    const files: string[] = [];
    const walk = (dir: string) => {
      for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
        const full = path.join(dir, entry.name);
        if (entry.isDirectory()) walk(full);
        else files.push(path.relative(wrappers, full));
      }
    };
    walk(wrappers);
    const swift = files.filter((file) => file.endsWith('.swift'));
    const objc = files.filter((file) => /\.mm?$/.test(file));
    expect(swift.length).toBeGreaterThan(0);
    expect(objc.length).toBeGreaterThan(0);

    const targetBlock = (name: string) => {
      const start = text.indexOf(`name: "${name}"`);
      return text.slice(start, text.indexOf('        ),', start));
    };
    for (const file of swift) {
      expect(targetBlock('customerio_reactnative')).toContain(`"${file}"`);
      expect(targetBlock('CustomerIOReactNativeObjC')).not.toContain(
        `"${file}"`
      );
    }
    for (const file of objc) {
      expect(targetBlock('CustomerIOReactNativeObjC')).toContain(
        `"wrappers/${file}"`
      );
      expect(targetBlock('customerio_reactnative')).not.toContain(`"${file}"`);
    }
  });

  it('depends on remote React when React Native runs in remote mode', () => {
    run({
      packageRef: {
        name: 'react-native',
        url: 'https://github.com/facebook/react-native-spm.git',
        version: '0.88.0',
      },
      products: [{ name: 'ReactHeaders', package: 'react-native-spm' }],
    });
    const text = manifest();
    expect(text).toContain(
      '.package(url: "https://github.com/facebook/react-native-spm.git", exact: "0.88.0")'
    );
    expect(text).not.toContain('React-GeneratedCode');
  });

  it('stops with a clear error when React Native passes no React dependency', () => {
    expect(() => run(null)).toThrow('npx react-native spm update');
  });
});

describe('package.json', () => {
  const pkg = require('../package.json');

  it('registers the plugin and ships it', () => {
    expect(pkg.swiftpmConfig).toEqual({
      name: 'customerio-reactnative',
      autolinkingPlugin: './spm/autolinking-plugin.js',
      // `npx react-native spm scaffold` would otherwise translate the podspec into an unused
      // Package.swift inside the installed package.
      scaffold: false,
    });
    expect(pkg.files).toContain('spm');
    expect(
      fs.existsSync(path.join(repoRoot, pkg.swiftpmConfig.autolinkingPlugin))
    ).toBe(true);
  });
});
