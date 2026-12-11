/**
 * Unit tests for the Notification Inbox counts bridge: total and unopened counts, the unopened
 * count listener and mark all as opened.
 */

jest.mock('react-native', () => ({
  Platform: {
    OS: 'ios',
    select: (spec: { [key: string]: unknown }) =>
      spec.ios ?? spec.default ?? undefined,
  },
}));

jest.mock('../src/native-logger-listener', () => ({
  NativeLoggerListener: { warn: jest.fn(), initialize: jest.fn() },
}));

// Fake native TurboModule. `onInboxUnopenedCountChanged` behaves like a codegen event emitter:
// every JS emitter it is given receives every event until its subscription is removed.
jest.mock('../src/specs/modules/NativeCustomerIOMessagingInApp', () => {
  const emitters = new Set<Function>();
  const nativeModule = {
    getTotalCount: jest.fn(),
    getUnopenedCount: jest.fn(),
    markAllMessagesOpened: jest.fn(),
    registerUnopenedCountListener: jest.fn(),
    unregisterUnopenedCountListener: jest.fn(),
    onInboxUnopenedCountChanged: jest.fn((emitter) => {
      emitters.add(emitter);
      return { remove: () => emitters.delete(emitter) };
    }),
    __emit: (payload: unknown) =>
      emitters.forEach((emitter) => emitter(payload)),
  };
  return { __esModule: true, default: nativeModule };
});

import { NativeLoggerListener } from '../src/native-logger-listener';
import { NotificationInbox } from '../src/notification-inbox';
import NativeMock from '../src/specs/modules/NativeCustomerIOMessagingInApp';

const native = NativeMock as unknown as {
  getTotalCount: jest.Mock;
  getUnopenedCount: jest.Mock;
  markAllMessagesOpened: jest.Mock;
  registerUnopenedCountListener: jest.Mock;
  unregisterUnopenedCountListener: jest.Mock;
  onInboxUnopenedCountChanged: jest.Mock;
  __emit: (data: unknown) => void;
};

const warn = NativeLoggerListener.warn as jest.Mock;

describe('NotificationInbox counts', () => {
  const inbox = new NotificationInbox();
  // Every subscription a test creates, removed after it so module-level state never leaks.
  let subscriptions: { remove: () => void }[] = [];

  const subscribe = (topic?: string) => {
    const counts: number[] = [];
    const subscription = inbox.subscribeToUnopenedCount(
      { onUnopenedCountChanged: (count) => counts.push(count) },
      topic
    );
    subscriptions.push(subscription);
    return { counts, subscription };
  };

  beforeEach(() => {
    jest.clearAllMocks();
  });

  afterEach(() => {
    subscriptions.forEach((subscription) => subscription.remove());
    subscriptions = [];
  });

  describe('getTotalCount / getUnopenedCount', () => {
    it('resolves with the native count and passes the topic through', async () => {
      native.getTotalCount.mockResolvedValue(5);
      native.getUnopenedCount.mockResolvedValue(2);

      await expect(inbox.getTotalCount('Promo')).resolves.toBe(5);
      await expect(inbox.getUnopenedCount('Promo')).resolves.toBe(2);

      expect(native.getTotalCount).toHaveBeenCalledWith('Promo');
      expect(native.getUnopenedCount).toHaveBeenCalledWith('Promo');
    });

    it('rejects like getMessages when the inbox is not available', async () => {
      const error = Object.assign(new Error('not available'), {
        code: 'INBOX_NOT_AVAILABLE',
      });
      native.getUnopenedCount.mockRejectedValue(error);

      await expect(inbox.getUnopenedCount()).rejects.toBe(error);
    });
  });

  describe('markAllMessagesOpened', () => {
    it('resolves once the native call resolves and passes the topic through', async () => {
      let resolveNative: () => void = () => {};
      native.markAllMessagesOpened.mockReturnValue(
        new Promise<void>((resolve) => {
          resolveNative = resolve;
        })
      );

      let settled = false;
      const result = inbox.markAllMessagesOpened('news').then(() => {
        settled = true;
      });
      await Promise.resolve();
      expect(settled).toBe(false);

      resolveNative();
      await result;
      expect(settled).toBe(true);
      expect(native.markAllMessagesOpened).toHaveBeenCalledWith('news');
    });
  });

  describe('subscribeToUnopenedCount', () => {
    // The id the native side was given for the most recent subscription.
    const lastSubscriptionId = () =>
      native.registerUnopenedCountListener.mock.lastCall![0];

    it('registers a native listener for the topic and delivers each count it sends', () => {
      const { counts } = subscribe('promo');
      const subscriptionId = lastSubscriptionId();
      expect(native.registerUnopenedCountListener).toHaveBeenCalledWith(
        subscriptionId,
        'promo'
      );

      native.__emit({ subscriptionId, count: 3 });
      native.__emit({ subscriptionId, count: 2 });
      native.__emit({ subscriptionId, count: 0 });

      expect(counts).toEqual([3, 2, 0]);
    });

    it('delivers only the counts for its own subscription', () => {
      const all = subscribe();
      const allId = lastSubscriptionId();
      const promo = subscribe('promo');
      const promoId = lastSubscriptionId();
      expect(promoId).not.toBe(allId);

      native.__emit({ subscriptionId: allId, count: 4 });
      native.__emit({ subscriptionId: promoId, count: 1 });

      expect(all.counts).toEqual([4]);
      expect(promo.counts).toEqual([1]);
    });

    it('remove() stops delivery and unregisters only its own native listener', () => {
      const first = subscribe('promo');
      const firstId = lastSubscriptionId();
      const second = subscribe('promo');
      const secondId = lastSubscriptionId();

      first.subscription.remove();
      native.__emit({ subscriptionId: firstId, count: 5 });
      native.__emit({ subscriptionId: secondId, count: 5 });

      expect(native.unregisterUnopenedCountListener).toHaveBeenCalledTimes(1);
      expect(native.unregisterUnopenedCountListener).toHaveBeenCalledWith(
        firstId
      );
      expect(first.counts).toEqual([]);
      expect(second.counts).toEqual([5]);
    });

    it('ignores a count React Native queued before remove()', () => {
      const { counts, subscription } = subscribe();
      const subscriptionId = lastSubscriptionId();
      // React Native keeps a callback it already queued for JS, even once the subscription is gone.
      const queuedCallback =
        native.onInboxUnopenedCountChanged.mock.lastCall![0];

      subscription.remove();
      queuedCallback({ subscriptionId, count: 3 });

      expect(counts).toEqual([]);
    });

    it('detaches its JS callback when registering the native listener fails', () => {
      native.registerUnopenedCountListener.mockImplementationOnce(() => {
        throw new Error('boom');
      });

      const { counts } = subscribe();
      const subscriptionId = lastSubscriptionId();
      native.__emit({ subscriptionId, count: 3 });

      expect(warn).toHaveBeenCalled();
      expect(counts).toEqual([]);
    });

    it('returns a no-op subscription when attaching the listener fails', () => {
      native.onInboxUnopenedCountChanged.mockImplementationOnce(() => {
        throw new Error('boom');
      });

      const { subscription } = subscribe();

      expect(warn).toHaveBeenCalled();
      expect(native.registerUnopenedCountListener).not.toHaveBeenCalled();
      expect(() => subscription.remove()).not.toThrow();
      expect(native.unregisterUnopenedCountListener).not.toHaveBeenCalled();
    });
  });
});
