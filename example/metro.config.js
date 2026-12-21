const path = require('path');
const { getDefaultConfig } = require('@react-native/metro-config');

/**
 * Metro configuration
 * https://facebook.github.io/metro/docs/configuration
 *
 * @type {import('metro-config').MetroConfig}
 */
const defaultConfig = getDefaultConfig(__dirname);

// Import aliases, kept in step with `compilerOptions.paths` in tsconfig.json.
// `@screens-context` comes before `@screens` so the longer name wins.
const aliases = [
  ['@screens-context', 'src/screens/context.ts'],
  ['@assets', 'src/assets'],
  ['@components', 'src/components'],
  ['@screens', 'src/screens'],
  ['@services', 'src/services'],
  ['@colors', 'src/colors'],
  ['@utils', 'src/utils'],
  ['@navigation', 'src/navigation'],
];

const resolveAlias = (moduleName) => {
  for (const [alias, target] of aliases) {
    if (moduleName === alias || moduleName.startsWith(`${alias}/`)) {
      return path.join(__dirname, target, moduleName.slice(alias.length));
    }
  }
  return null;
};

module.exports = {
  ...defaultConfig,
  resolver: {
    ...defaultConfig.resolver,
    // Only the app's own files use the aliases, so a dependency's scoped package such as
    // `@colors/colors` is never rewritten.
    resolveRequest: (context, moduleName, platform) => {
      const aliased = context.originModulePath.includes(
        `${path.sep}node_modules${path.sep}`
      )
        ? null
        : resolveAlias(moduleName);
      return context.resolveRequest(context, aliased ?? moduleName, platform);
    },
  },
};
