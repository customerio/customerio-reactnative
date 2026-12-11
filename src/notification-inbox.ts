import { type EventSubscription } from 'react-native';
import { NativeLoggerListener } from './native-logger-listener';
import NativeCustomerIOMessagingInApp from './specs/modules/NativeCustomerIOMessagingInApp';
import type {
  InboxMessage,
  NotificationInboxChangeListener,
  NotificationInboxUnopenedCountListener,
} from './types';
import { ensureNativeModule } from './utils/native-bridge';

// Reference to the native CustomerIO In-App Messaging module
const nativeModule = ensureNativeModule(NativeCustomerIOMessagingInApp);

/**
 * Public API methods for NotificationInbox.
 * Define the TypeScript API here with proper types (InboxMessage instead of UnsafeObject).
 *
 * @internal
 */
interface NotificationInboxPublicSpec {
  getMessages(topic?: string): Promise<InboxMessage[]>;
  subscribeToMessages(
    listener: NotificationInboxChangeListener,
    topic?: string
  ): EventSubscription;
  markMessageOpened(message: InboxMessage): void;
  markMessageUnopened(message: InboxMessage): void;
  markMessageDeleted(message: InboxMessage): void;
  trackMessageClicked(message: InboxMessage, actionName?: string): void;
  getTotalCount(topic?: string): Promise<number>;
  getUnopenedCount(topic?: string): Promise<number>;
  subscribeToUnopenedCount(
    listener: NotificationInboxUnopenedCountListener,
    topic?: string
  ): EventSubscription;
  markAllMessagesOpened(topic?: string): Promise<void>;
}

/**
 * Native inbox methods from CodegenSpec that should be excluded from CustomerIOInAppMessaging.
 * Includes both public methods (in NotificationInboxPublicSpec) and internal methods.
 *
 * @internal
 */
export type NotificationInboxSpec =
  | keyof NotificationInboxPublicSpec
  | 'subscribeToMessagesChanged'
  | 'setupInboxListener'
  | 'registerUnopenedCountListener'
  | 'unregisterUnopenedCountListener'
  | 'onInboxUnopenedCountChanged';

/** Identifies each unopened count subscription to the native side. */
let nextUnopenedCountSubscriptionId = 0;

/**
 * Returns a subscription that does nothing, used when attaching a listener fails.
 */
function noopSubscription(): EventSubscription {
  return {
    remove: () => {},
    eventType: '',
    key: 0,
    subscriber: null as any,
  } as EventSubscription;
}

/**
 * Helper function to parse raw inbox message from native layer
 * @internal
 */
export function parseInboxMessage(raw: any): InboxMessage {
  return {
    queueId: raw.queueId,
    deliveryId: raw.deliveryId ?? undefined,
    expiry: raw.expiry ?? undefined,
    sentAt: raw.sentAt,
    topics: raw.topics || [],
    type: raw.type,
    opened: raw.opened,
    priority: raw.priority ?? undefined,
    properties: raw.properties || {},
  };
}

/**
 * Manages inbox messages for the current user.
 *
 * @public
 */
export class NotificationInbox implements NotificationInboxPublicSpec {
  /**
   * Gets inbox messages.
   */
  async getMessages(topic?: string): Promise<InboxMessage[]> {
    const rawMessages = await nativeModule.getMessages(topic);
    return rawMessages.map(parseInboxMessage);
  }

  /**
   * Subscribes to inbox message changes.
   * Optionally filter messages by topic.
   */
  subscribeToMessages(
    listener: NotificationInboxChangeListener,
    topic?: string
  ): EventSubscription {
    const emitter = (data: any) => {
      let messages = (data.messages || []).map(parseInboxMessage);

      // Filter by topic if specified (case-insensitive)
      if (topic) {
        const topicLower = topic.toLowerCase();
        messages = messages.filter((msg: InboxMessage) =>
          msg.topics.some((t) => t.toLowerCase() === topicLower)
        );
      }

      listener.onMessagesChanged(messages);
    };

    try {
      // Set up the native inbox listener before subscribing to events
      // This will automatically trigger onMessagesChanged with current messages
      nativeModule.setupInboxListener();

      // Register TurboModule event listener and return subscription
      return nativeModule.subscribeToMessagesChanged(emitter);
    } catch (error) {
      NativeLoggerListener.warn(
        'Failed to attach inbox change listener:',
        error
      );
      // Return a no-op subscription to maintain backwards compatibility
      return noopSubscription();
    }
  }

  /**
   * Gets how many inbox messages the current user has.
   *
   * Reads what is on the device, never the server. Counts the messages
   * {@link NotificationInbox.getMessages} returns for the same topic, leaving out any whose
   * `expiry` has passed.
   *
   * @param topic - Optional topic filter, matched the same way as `getMessages` (case-insensitive).
   *   Omit it to count every message.
   * @returns The number of inbox messages, or 0 when no user is identified.
   */
  async getTotalCount(topic?: string): Promise<number> {
    return nativeModule.getTotalCount(topic);
  }

  /**
   * Gets how many inbox messages the current user has not opened yet, for example for an
   * app-icon or tab badge.
   *
   * Reads what is on the device, never the server. Counts the messages
   * {@link NotificationInbox.getMessages} returns for the same topic whose `opened` is `false`,
   * leaving out any whose `expiry` has passed.
   *
   * @param topic - Optional topic filter, matched the same way as `getMessages` (case-insensitive).
   *   Omit it to count every message.
   * @returns The number of unopened inbox messages, or 0 when no user is identified.
   */
  async getUnopenedCount(topic?: string): Promise<number> {
    return nativeModule.getUnopenedCount(topic);
  }

  /**
   * Subscribes to the number of unopened inbox messages, for keeping a badge current.
   *
   * The listener is called with the current count right after subscribing, then again only when
   * the count changes, including 0 when the user logs out or the profile is reset. The count
   * always equals {@link NotificationInbox.getUnopenedCount} for the same topic, so expired
   * messages are left out. A message expiring is not an inbox change on its own, so the count
   * catches up at the next change; subscribe again (for example when the app comes to the
   * foreground) for a fresh value.
   *
   * Subscribe after `CustomerIO.initialize` with in-app messaging: a subscription made before
   * then never receives a count, the same as {@link NotificationInbox.subscribeToMessages}.
   *
   * @param listener - Receives the unopened count.
   * @param topic - Optional topic filter, matched the same way as `getMessages` (case-insensitive).
   *   Omit it to count every message.
   * @returns An EventSubscription; call `.remove()` to stop listening.
   */
  subscribeToUnopenedCount(
    listener: NotificationInboxUnopenedCountListener,
    topic?: string
  ): EventSubscription {
    const subscriptionId = ++nextUnopenedCountSubscriptionId;
    let removed = false;
    // Every subscription's counts arrive on the same event, tagged with the subscription's id.
    // React Native can still run a callback it queued before remove(), hence the removed check.
    const emitter = (data: any) => {
      if (!removed && data.subscriptionId === subscriptionId) {
        listener.onUnopenedCountChanged(data.count);
      }
    };

    let subscription: EventSubscription | undefined;
    try {
      subscription = nativeModule.onInboxUnopenedCountChanged(emitter);
      nativeModule.registerUnopenedCountListener(subscriptionId, topic);
    } catch (error) {
      subscription?.remove();
      NativeLoggerListener.warn(
        'Failed to attach inbox unopened count listener:',
        error
      );
      return noopSubscription();
    }

    const originalRemove = subscription.remove.bind(subscription);
    subscription.remove = () => {
      if (removed) {
        return;
      }
      removed = true;
      originalRemove();
      nativeModule.unregisterUnopenedCountListener(subscriptionId);
    };
    return subscription;
  }

  /**
   * Marks an inbox message as opened/read.
   */
  markMessageOpened(message: InboxMessage) {
    nativeModule.markMessageOpened(message);
  }

  /**
   * Marks an inbox message as unopened/unread.
   */
  markMessageUnopened(message: InboxMessage) {
    nativeModule.markMessageUnopened(message);
  }

  /**
   * Marks an inbox message as deleted.
   */
  markMessageDeleted(message: InboxMessage) {
    nativeModule.markMessageDeleted(message);
  }

  /**
   * Marks every inbox message that is unopened right now as opened, for a "mark all as read"
   * action. Acts on the messages {@link NotificationInbox.getUnopenedCount} counts, so expired
   * messages are left as they are.
   *
   * Each message goes through the same path as {@link NotificationInbox.markMessageOpened}, so
   * each one is synced with the server and reports its opened metric. Messages that arrive while
   * it runs are left unopened. If the user changes or logs out while it runs, it stops, so no
   * message is marked for the new user. Messages it already marked stay marked.
   *
   * @param topic - Optional topic filter, matched the same way as `getMessages` (case-insensitive).
   *   Omit it to mark every message.
   * @returns A promise that resolves once the messages show as opened on the device, so a count
   *   read after it resolves reflects the change. Server sync finishes in the background.
   */
  async markAllMessagesOpened(topic?: string): Promise<void> {
    await nativeModule.markAllMessagesOpened(topic);
  }

  /**
   * Tracks a click event for an inbox message.
   */
  trackMessageClicked(message: InboxMessage, actionName?: string) {
    nativeModule.trackMessageClicked(message, actionName);
  }
}
