import { TurboModuleRegistry, type TurboModule } from 'react-native';
import type {
  EventEmitter,
  UnsafeObject,
} from 'react-native/Libraries/Types/CodegenTypes';

/**
 * Native module specification for CustomerIO In-App Messaging React Native SDK
 *
 * @see NativeCustomerIO.ts for detailed documentation on TurboModule patterns,
 * Codegen compatibility, and type safety approach.
 */

/** TurboModule interface for CustomerIO In-App Messaging native operations */
export interface Spec extends TurboModule {
  dismissMessage(): void;
  pauseMessageDisplay(): void;
  resumeMessageDisplay(): void;
  // Carries the CioColorScheme string value; the enum itself cannot cross Codegen.
  setColorScheme(colorScheme: string): void;
  readonly onInAppEventReceived: EventEmitter<UnsafeObject>;
  // Notification Inbox event listener methods.
  // Registers/unregisters a native forwarder with the SDK so inbox events
  // (action taken, shown, opened, dismissed) are emitted to JS. Distinct from
  // onInAppEventReceived so inbox events never collide with in-app events.
  registerInboxEventListener(): void;
  unregisterInboxEventListener(): void;
  readonly onInboxEventReceived: EventEmitter<UnsafeObject>;
  // Notification Inbox related methods
  setupInboxListener(): void;
  readonly subscribeToMessagesChanged: EventEmitter<UnsafeObject>;
  getMessages(topic?: string): Promise<UnsafeObject[]>;
  markMessageOpened(message: UnsafeObject): void;
  markMessageUnopened(message: UnsafeObject): void;
  markMessageDeleted(message: UnsafeObject): void;
  trackMessageClicked(message: UnsafeObject, actionName?: string): void;
  // Notification Inbox counts. Both read the device's local inbox state only.
  getTotalCount(topic?: string): Promise<number>;
  getUnopenedCount(topic?: string): Promise<number>;
  // Resolves once local state shows the messages opened.
  markAllMessagesOpened(topic?: string): Promise<void>;
  // One native unopened count listener per JS subscription. After registering, the native side
  // emits the current count on onInboxUnopenedCountChanged, then again whenever it changes, until
  // the listener is unregistered. Payload: { subscriptionId: number, count: number }.
  registerUnopenedCountListener(subscriptionId: number, topic?: string): void;
  unregisterUnopenedCountListener(subscriptionId: number): void;
  readonly onInboxUnopenedCountChanged: EventEmitter<UnsafeObject>;
}

export default TurboModuleRegistry.getEnforcing<Spec>(
  'NativeCustomerIOMessagingInApp'
);
