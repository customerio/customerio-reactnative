import type { CioColorScheme, ModalPresentationAndroid } from './in-app';
import type { NotificationInboxAccessibilityLabels } from './inbox';
import type { LiveActivitiesConfig } from './live-activities';
import type { PushClickBehaviorAndroid } from './push';

/**
 * Key-value pairs for custom user attributes and event properties.
 *
 * Provides a type-safe interface for passing custom data to CustomerIO.
 * While the native bridge uses generic Object types for Codegen compatibility,
 * this type gives developers better TypeScript intellisense and validation.
 *
 * @example
 * ```typescript
 * const attributes: CustomAttributes = {
 *   age: 25,
 *   email: 'user@example.com',
 *   preferences: { theme: 'dark' }
 * };
 * ```
 *
 * @public
 */
export type CustomAttributes = Record<string, any>;

/**
 * Parameters for identifying a user in CustomerIO.
 *
 * @param userId - Unique identifier for the user (email, username, etc.)
 * @param traits - Additional user attributes and properties
 *
 * @public
 */
export interface IdentifyParams {
  userId?: string;
  traits?: CustomAttributes;
}

/**
 * Configuration options for initializing the CustomerIO SDK.
 *
 * @param cdpApiKey - Customer Data Platform API key from CustomerIO dashboard
 * @param migrationSiteId - Legacy site ID for migrating from tracking API
 * @param region - Data center region (US or EU)
 * @param logLevel - SDK logging verbosity level
 * @param apiHost - Override the CDP API host. Use to route SDK traffic through a first-party proxy.
 * @param cdnHost - Override the CDN host. Use to route SDK traffic through a first-party proxy.
 * @param flushAt - Number of events to batch before sending
 * @param flushInterval - Time interval (seconds) to flush events
 * @param screenViewUse - How to handle screen view tracking
 * @param trackApplicationLifecycleEvents - Auto-track app lifecycle events
 * @param autoTrackDeviceAttributes - Auto-track device information
 * @param inApp - In-app messaging configuration
 * @param push - Push notification configuration
 *
 * @public
 */
export type CioConfig = {
  cdpApiKey: string;
  migrationSiteId?: string;
  region?: CioRegion;
  logLevel?: CioLogLevel;
  apiHost?: string;
  cdnHost?: string;
  flushAt?: number;
  flushInterval?: number;
  screenViewUse?: ScreenView;
  trackApplicationLifecycleEvents?: boolean;
  autoTrackDeviceAttributes?: boolean;
  inApp?: {
    /**
     * Workspace site ID. Optional when `cdpApiKey` is a public `pk_` key, which identifies the
     * workspace. Pass `inApp: {}` to turn on in-app messaging without one.
     */
    siteId?: string;
    /**
     * Color scheme used to render in-app messages. Defaults to `CioColorScheme.Auto`, which
     * follows the device appearance. Set it when the app has its own appearance setting that
     * can disagree with the operating system.
     *
     * Can be changed after initialization with `CustomerIO.inAppMessaging.setColorScheme`.
     */
    colorScheme?: CioColorScheme;
    /**
     * Starts with popups paused until `CustomerIO.inAppMessaging.resumeMessageDisplay` is called.
     * Inline messages and the inbox are not affected. Defaults to `false`.
     *
     * Only the first `initialize` in the app's process reads this. If JavaScript starts again in the
     * same process, such as after a reload, the earlier pause state stays. Call
     * `pauseMessageDisplay` or `resumeMessageDisplay` after `initialize` to set a known state.
     */
    messageDisplayPaused?: boolean;
    /**
     * Accessibility labels for the Visual Notification Inbox. Optional; an omitted label leaves
     * that element unlabeled rather than falling back to English.
     */
    notificationInboxAccessibilityLabels?: NotificationInboxAccessibilityLabels;
    /** Android-only in-app configuration. Has no effect on iOS. */
    android?: {
      /**
       * How modal in-app messages are shown on Android. Use
       * `ModalPresentationAndroid.HostWindow` when your main activity uses `singleInstance`, a
       * custom or empty `taskAffinity`, or a document launch mode, where modal messages can
       * behave incorrectly. Defaults to `ModalPresentationAndroid.Activity`.
       */
      modalPresentation?: ModalPresentationAndroid;
    };
  };
  push?: {
    android?: {
      pushClickBehavior?: PushClickBehaviorAndroid;
    };
  };
  location?: {
    /** Location tracking mode. Defaults to 'manual' if location config is provided. */
    trackingMode?: CioLocationTrackingMode;
  };
  /**
   * Geofence configuration. Providing this opts the app into geofence monitoring,
   * which runs automatically once enabled. Enabling geofence also enables the
   * Location module, which geofence depends on.
   */
  geofence?: {
    /**
     * How the SDK acquires location fixes for geofence monitoring. Defaults to
     * `AUTOMATIC` (the SDK acquires location itself on identify and app launch). Use
     * `MANUAL` to drive refreshes yourself via
     * `CustomerIO.geofence.refreshFromCurrentLocation()`.
     */
    locationMode?: CioGeofenceLocationMode;
  };
  /** iOS-only SDK configuration. Has no effect on Android. */
  ios?: {
    /**
     * Whether geofence transitions are delivered in real time on a background cold-wake.
     * When unset, defaults to on if the geofence module is enabled, off otherwise.
     */
    allowBackgroundDelivery?: boolean;
  };
  /** Live Activities (iOS) / Live Notifications (Android) configuration. */
  liveNotifications?: LiveActivitiesConfig;
};

/**
 * Log levels for CustomerIO SDK debugging and monitoring.
 *
 * Controls the verbosity of SDK logging output for debugging purposes.
 *
 * @public
 */
export enum CioLogLevel {
  /** No logging output */
  None = 'none',
  /** Only error messages */
  Error = 'error',
  /** Error and informational messages */
  Info = 'info',
  /** All messages including debug information */
  Debug = 'debug',
}

/**
 * Data center regions for CustomerIO API endpoints.
 *
 * @public
 */
export enum CioRegion {
  US = 'US',
  EU = 'EU',
}

/**
 * Screen view tracking behavior configuration.
 *
 * Defines how the SDK should handle automatic screen view events
 * for analytics and in-app message targeting.
 *
 * @public
 */
export enum ScreenView {
  /** Send screen events to destinations and display in-app messages */
  All = 'all',
  /** Only display in-app messages, don't send to destinations */
  InApp = 'inApp',
}

/**
 * Location tracking mode for the CustomerIO Location module.
 *
 * @public
 */
export enum CioLocationTrackingMode {
  /** Location tracking is disabled. All location operations no-op. */
  Off = 'OFF',
  /** Host app controls when location is captured (default when location config is provided). */
  Manual = 'MANUAL',
  /** SDK auto-captures location once per app launch when the app becomes active. */
  OnAppStart = 'ON_APP_START',
}

/**
 * How the Geofence module acquires location fixes.
 *
 * @public
 */
export enum CioGeofenceLocationMode {
  /** SDK acquires location itself (on identify and app launch). Default. */
  Automatic = 'AUTOMATIC',
  /** Host drives refreshes via `CustomerIO.geofence.refreshFromCurrentLocation()`. */
  Manual = 'MANUAL',
}

/**
 * Enum to specify the type of metric for tracking
 *
 * @public
 */
export enum MetricEvent {
  /** Push notification was delivered to the device */
  Delivered = 'delivered',
  /** Push notification was opened by the user */
  Opened = 'opened',
  /** Push notification resulted in a conversion */
  Converted = 'converted',
}
