/**
 * In-app message data structure for event callbacks.
 *
 * Contains metadata about displayed in-app messages that can be used
 * for tracking user interactions and message performance analytics.
 *
 * @public
 */
export interface InAppMessage {
  /** Unique identifier for the message template */
  messageId: string;
  /** Unique identifier for this specific message delivery */
  deliveryId?: string;
  /** Element ID for inline message UI component that was interacted with */
  elementId?: string;
}

/**
 * Enum to represent the type of event triggered by in-app event callback.
 *
 * @public
 */
export enum InAppMessageEventType {
  errorWithMessage = 'errorWithMessage',
  messageActionTaken = 'messageActionTaken',
  messageDismissed = 'messageDismissed',
  messageShown = 'messageShown',
}

/**
 * Color scheme used to render in-app messages.
 *
 * Selects which of the light/dark variants authored in the Customer.io editor is
 * rendered. Use it when the app has its own appearance setting that can disagree with
 * the operating system: `Auto` follows the device, while `Light` and `Dark` pin the
 * variant regardless of it.
 *
 * The string values are the wire contract shared with both native SDKs, which match
 * them lowercase and resolve anything unrecognized to `auto` — so they must stay
 * exactly as written here even if the members are renamed.
 *
 * @public
 */
export enum CioColorScheme {
  /** Follow the device's current appearance. The default when unset. */
  Auto = 'auto',
  /** Always render the light variant, whatever the device is set to. */
  Light = 'light',
  /** Always render the dark variant, whatever the device is set to. */
  Dark = 'dark',
}

/**
 * How modal in-app messages are shown on Android. Android only; no effect on iOS.
 *
 * @public
 */
export enum ModalPresentationAndroid {
  /** Show modal messages in their own activity. The default. */
  Activity = 'ACTIVITY',
  /**
   * Show modal messages in the window of the app's current activity. Use when the main
   * activity uses `singleInstance`, a custom or empty `taskAffinity`, or a document launch
   * mode, where modal messages can behave incorrectly.
   */
  HostWindow = 'HOST_WINDOW',
}

/**
 * Represents an inbox message for a user.
 *
 * Inbox messages are persistent messages that can be displayed in a message center or inbox UI.
 * They support read/unread states, expiration, and custom properties.
 *
 * @public
 */
export interface InboxMessage {
  /** Internal queue identifier (for SDK use) */
  queueId: string;
  /** Unique identifier for this message delivery */
  deliveryId?: string;
  /** Expiration date for the message. Messages may be hidden after this date. */
  expiry?: number;
  /** Date when the message was sent (Unix timestamp in milliseconds) */
  sentAt: number;
  /** List of topic identifiers associated with this message */
  topics: string[];
  /** Message type identifier */
  type: string;
  /** Whether the user has opened/read this message */
  opened: boolean;
  /** Priority for message ordering. Lower values = higher priority (e.g., 1 is higher priority than 100) */
  priority?: number;
  /** Custom key-value properties associated with this message */
  properties: Record<string, any>;
}

/**
 * Listener for notification inbox message changes.
 *
 * Receives real-time notifications when inbox messages are added, updated, or removed.
 * Callbacks are invoked on the main thread for safe UI updates.
 *
 * @public
 */
export type NotificationInboxChangeListener = {
  onMessagesChanged: (messages: InboxMessage[]) => void;
};

/**
 * Listener for the number of unopened notification inbox messages, for example to drive an
 * app-icon or tab badge.
 *
 * Called with the current count as soon as it is subscribed, then again only when the count
 * changes, including 0 when the user logs out or the profile is reset.
 *
 * @public
 */
export type NotificationInboxUnopenedCountListener = {
  onUnopenedCountChanged: (count: number) => void;
};
