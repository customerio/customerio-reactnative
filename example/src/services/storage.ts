import { User } from '@utils';
import { Platform, Settings } from 'react-native';
import {
  CioConfig,
  CioLocationTrackingMode,
  CioLogLevel,
  CioRegion,
  LiveActivityTemplate,
} from 'customerio-reactnative';
import { Env } from '../env';

const USER_STORAGE_KEY = 'user';
const CIO_CONFIG_STORAGE_KEY = 'cioConfig';

type KeyValueStore = {
  getItem(key: string): Promise<string | null>;
  setItem(key: string, value: string): Promise<void>;
  removeItem(key: string): Promise<void>;
  clear(): Promise<void>;
};

// On iOS the app keeps its two values in NSUserDefaults through React Native's built-in Settings
// module. async-storage ships no Swift Package Manager support, which iOS builds now need, so
// react-native.config.js turns off its iOS autolinking. Android keeps AsyncStorage, loaded only
// there because the package throws on import when its native module is missing.
const keyValueStore: KeyValueStore =
  Platform.OS === 'ios'
    ? {
        getItem: async (key) => {
          const value: unknown = Settings.get(key);
          return typeof value === 'string' ? value : null;
        },
        setItem: async (key, value) => Settings.set({ [key]: value }),
        removeItem: async (key) => Settings.set({ [key]: null }),
        clear: async () =>
          Settings.set({
            [USER_STORAGE_KEY]: null,
            [CIO_CONFIG_STORAGE_KEY]: null,
          }),
      }
    : require('@react-native-async-storage/async-storage').default;

type Config = Partial<CioConfig>;

const createDefaultConfig = (env: Env | null | undefined): Config => {
  return {
    cdpApiKey: env?.API_KEY ?? '',
    inApp: {
      siteId: env?.SITE_ID ?? '',
    },
    region: CioRegion.US,
    logLevel: CioLogLevel.Debug,
    trackApplicationLifecycleEvents: true,
    location: {
      trackingMode: CioLocationTrackingMode.Manual,
    },
    // Opt into geofence monitoring. Runs automatically once enabled and implies the
    // Location module above.
    geofence: {},
    liveNotifications: {
      types: [
        LiveActivityTemplate.Segments,
        LiveActivityTemplate.CountdownTimer,
      ],
      customType: 'io.customer.livenotifications.custom.rideshare',
    },
  };
};

export class Storage {
  private user: User | null = null;
  private config: Config | null = null;
  private static defaultConfig: Config;

  static readonly setEnv = (env: Env) => {
    Storage.defaultConfig = createDefaultConfig(env);
  };

  static readonly instance: Storage = new Storage();

  private constructor() {}

  readonly loadAll = async () => {
    if (!this.user || !this.config) {
      await this.loadFromStorage();
    }
  };

  private readonly loadFromStorage = async () => {
    const userJsonPayload = await keyValueStore.getItem(USER_STORAGE_KEY);
    const cioConfigJsonPayload = await keyValueStore.getItem(
      CIO_CONFIG_STORAGE_KEY
    );

    this.user = userJsonPayload ? JSON.parse(userJsonPayload) : null;
    // Merge persisted config over defaults so newly added default keys (e.g. the
    // geofence opt-in) are present for installs saved before those keys existed.
    this.config = cioConfigJsonPayload
      ? { ...Storage.defaultConfig, ...JSON.parse(cioConfigJsonPayload) }
      : null;
  };

  readonly getUser = () => {
    return this.user;
  };

  readonly setUser = async (user: User) => {
    await keyValueStore.setItem(USER_STORAGE_KEY, JSON.stringify(user));
    this.user = user;
  };

  readonly removeUser = async () => {
    this.user = null;
    await keyValueStore.removeItem(USER_STORAGE_KEY);
  };

  readonly setCioConfig = async (cioConfig: CioConfig) => {
    this.config = cioConfig as Config;
    await keyValueStore.setItem(
      CIO_CONFIG_STORAGE_KEY,
      JSON.stringify(this.config)
    );
  };

  readonly getCioConfig = (): CioConfig => {
    return this.config as CioConfig;
  };

  readonly getDefaultCioConfig = (): Partial<CioConfig> => {
    return Storage.defaultConfig;
  };

  readonly resetCioConfig = async () => {
    this.config = {
      ...Storage.defaultConfig,
      apiHost: this.config?.apiHost,
      cdnHost: this.config?.cdnHost,
    };

    await keyValueStore.setItem(
      CIO_CONFIG_STORAGE_KEY,
      JSON.stringify(this.config)
    );
  };

  readonly clear = async () => {
    return keyValueStore.clear();
  };
}
