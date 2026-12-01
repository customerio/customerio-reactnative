const path = require('path');
const pkg = require('../package.json');

/** @type import("@react-native-community/cli-types").Config */
module.exports = {
  dependencies: {
    // Autolink the SDK from this checkout, so native changes build without repacking.
    [pkg.name]: {
      root: path.join(__dirname, '..'),
      // Codegen fails without explicitly configured platforms.
      platforms: {
        ios: {},
        android: {},
      },
    },
    // async-storage ships no Swift Package Manager support, so iOS uses React Native's Settings
    // module instead (src/services/storage.ts). Android still autolinks it.
    '@react-native-async-storage/async-storage': {
      platforms: {
        ios: null,
      },
    },
  },
};
