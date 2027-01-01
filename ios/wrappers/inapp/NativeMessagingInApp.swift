import CioInternalCommon
import CioMessagingInApp
import Foundation
import React

// In-app messaging module for new React Native architecture (TurboModule)
@objc(NativeMessagingInApp)
public class NativeMessagingInApp: NSObject {
    // Reference to the ObjC event emitter for new architecture (TurboModule)
    private weak var objcEventEmitter: AnyObject?
    private lazy var inAppEventCallback: (_ body: [String: Any]) -> Void = { [weak self] body in
        self?.sendEvent(body: body)
    }

    private let logger: CioInternalCommon.Logger = DIGraphShared.shared.logger

    // Task that consumes the inbox messages stream
    private var messagesStreamTask: Task<Void, Never>?

    /// Tasks consuming the native unopened count stream, one per JS subscription, by subscription id.
    private var unopenedCountTasks: [Double: Task<Void, Never>] = [:]
    private let unopenedCountLock = NSLock()

    // Set ObjC event emitter reference for new architecture
    @objc
    public func setEventEmitter(_ emitter: AnyObject) {
        objcEventEmitter = emitter
    }

    // Initialize in-app event listener - called by React Native
    @objc
    public func initialize() {
        // Initialize in-app event listener - called by React Native
        ReactInAppEventListener.shared.setEventEmitter { [weak self] data in
            guard let self else { return }

            // Filter out nil values to convert [String: Any?] to [String: Any]
            let body = data.compactMapValues { $0 }
            inAppEventCallback(body)
        }
        // If MessagingInApp module has already been initialized, this sets the listener directly.
        // If this method is called early, accessing ReactInAppEventListener.shared will also register
        // it into the DI graph, making it available for access in Expo during auto-initialization.
        MessagingInApp.shared.setEventListener(ReactInAppEventListener.shared)

        // Note: Inbox change listener is set up lazily when inbox is first accessed via
        // setupInboxListener(), not here. Notification Inbox becomes available only after
        // CustomerIO.initialize() is called, which may not have happened yet at this point.
    }

    // Clear in-app event listener to prevent memory leaks - called by React Native
    @objc
    public func invalidate() {
        // Clear in-app event listener to prevent leaks
        clearInAppEventListener()
        clearInboxChangeListener()
        clearUnopenedCountListeners()
        unregisterInboxEventListener()
    }

    // MARK: - Inbox Event Listener

    /// Registers the native inbox event forwarder with the SDK and wires it to the ObjC event
    /// emitter. Called by React Native when a JS inbox event listener is registered.
    @objc(registerInboxEventListener)
    public func registerInboxEventListener() {
        ReactInboxEventListener.shared.setEventEmitter { [weak self] data in
            guard let self else { return }
            // Filter out nil values to convert [String: Any?] to [String: Any]
            let body = data.compactMapValues { $0 }
            self.sendInboxEvent(body: body)
        }
        MessagingInApp.shared.setInboxEventListener(ReactInboxEventListener.shared)
    }

    /// Unregisters the native inbox event forwarder from the SDK, restoring the SDK's default action
    /// handling. Called by React Native when the JS inbox event listener is removed.
    @objc(unregisterInboxEventListener)
    public func unregisterInboxEventListener() {
        MessagingInApp.shared.setInboxEventListener(nil)
        ReactInboxEventListener.shared.clearEventEmitter()
    }

    // Send inbox event to React Native layer using ObjC event emitter
    private func sendInboxEvent(body: [String: Any]) {
        guard let emitter = objcEventEmitter else {
            return
        }

        let selector = Selector(("emitOnInboxEventReceived:"))
        guard emitter.responds(to: selector) else {
            return
        }
        _ = emitter.perform(selector, with: body as NSDictionary)
    }

    /// Dismisses any currently displayed in-app message
    @objc(dismissMessage)
    public func dismissMessage() {
        MessagingInApp.shared.dismissMessage()
    }

    @objc(pauseMessageDisplay)
    public func pauseMessageDisplay() {
        guard ensureInitialized(for: "pauseMessageDisplay") else { return }
        MessagingInApp.shared.pauseMessageDisplay()
    }

    @objc(resumeMessageDisplay)
    public func resumeMessageDisplay() {
        guard ensureInitialized(for: "resumeMessageDisplay") else { return }
        MessagingInApp.shared.resumeMessageDisplay()
    }

    /// Logs an error and returns false when in-app messaging isn't set up, so `method` is ignored.
    private func ensureInitialized(for method: String) -> Bool {
        guard MessagingInApp.shared.hasBeenInitialized else {
            logger.error(
                "In-app messaging is not available, so \(method) was ignored. Ensure CustomerIO SDK is initialized with the inApp configuration."
            )
            return false
        }
        return true
    }

    /// Overrides the color scheme used to render in-app messages.
    ///
    /// Receives the raw value of the JavaScript `CioColorScheme`, since the enum itself cannot
    /// cross Codegen. An unrecognized value leaves the current scheme alone instead of resetting
    /// it to `.auto`, so a typo cannot quietly undo a scheme the app set correctly earlier — the
    /// Android bridge behaves the same way.
    ///
    /// The parameter is optional even though Codegen declares it non-null: untyped JavaScript can
    /// still pass `null` or `undefined`, which the bridge forwards as `nil`. Bridging that into a
    /// non-optional `String` would trap before the value could be reported, and Android accepts a
    /// nullable argument for the same reason, so a non-optional type here would also leave the two
    /// platforms behaving differently on the same input.
    @objc(setColorScheme:)
    public func setColorScheme(_ colorScheme: String?) {
        guard let resolved = Self.colorScheme(fromRawValue: colorScheme) else {
            logger.error(
                "Unrecognized in-app colorScheme '\(colorScheme ?? "nil")', expected one of auto, light, dark. Leaving the color scheme unchanged."
            )
            return
        }
        // Without this the call is dropped in silence: `setColorScheme` forwards through the
        // module's `implementation?`, which is nil until the SDK is initialized, and the only
        // trace is an `.info` line the default `.error` log level discards. Android logs this
        // case at error, so reporting it here is what keeps the two platforms diagnosable in the
        // same way. Logged rather than failed, again to match Android, which completes the call.
        guard MessagingInApp.shared.hasBeenInitialized else {
            logger.error(
                "In-app messaging is not available, so the color scheme was not applied. Ensure CustomerIO SDK is initialized with the inApp configuration."
            )
            return
        }
        MessagingInApp.shared.setColorScheme(resolved)
    }

    /// Maps the wrapper's lowercase wire value onto the native `ColorScheme`.
    ///
    /// Matched explicitly rather than handed to `MessagingInAppConfigBuilder`, which resolves
    /// anything unrecognized to `.auto`; here an unrecognized value has to stay distinguishable
    /// so it can be reported.
    private static func colorScheme(fromRawValue rawValue: String?) -> ColorScheme? {
        switch rawValue {
        case "auto": return .auto
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    // MARK: - Inbox Methods

    @objc(setupInboxListener)
    public func setupInboxListener() {
        setupInboxChangeListener()
    }

    @objc(getMessages:resolve:reject:)
    public func getMessages(topic: String?, resolve: @escaping RCTPromiseResolveBlock, reject: @escaping RCTPromiseRejectBlock) {
        guard let inbox = requireInboxInstance() else {
            reject(
                "INBOX_NOT_AVAILABLE",
                "Notification Inbox is not available. Ensure CustomerIO SDK is initialized.",
                nil
            )
            return
        }

        Task {
            // Use native topic filtering - SDK handles filtering and case sensitivity
            let messages = await inbox.getMessages(topic: topic)
            let messagesArray = messages.map { $0.toDictionary() }
            resolve(messagesArray)
        }
    }

    @objc(getTotalCount:resolve:reject:)
    public func getTotalCount(topic: String?, resolve: @escaping RCTPromiseResolveBlock, reject: @escaping RCTPromiseRejectBlock) {
        guard let inbox = requireInboxInstance() else {
            rejectInboxNotAvailable(reject)
            return
        }

        Task {
            let count = await inbox.getTotalCount(topic: topic)
            resolve(count)
        }
    }

    @objc(getUnopenedCount:resolve:reject:)
    public func getUnopenedCount(topic: String?, resolve: @escaping RCTPromiseResolveBlock, reject: @escaping RCTPromiseRejectBlock) {
        guard let inbox = requireInboxInstance() else {
            rejectInboxNotAvailable(reject)
            return
        }

        Task {
            let count = await inbox.getUnopenedCount(topic: topic)
            resolve(count)
        }
    }

    /// Resolves once the SDK has applied the marks to local state, so counts read afterwards are current.
    @objc(markAllMessagesOpened:resolve:reject:)
    public func markAllMessagesOpened(topic: String?, resolve: @escaping RCTPromiseResolveBlock, reject: @escaping RCTPromiseRejectBlock) {
        guard let inbox = requireInboxInstance() else {
            rejectInboxNotAvailable(reject)
            return
        }

        Task {
            await inbox.markAllMessagesOpened(topic: topic)
            resolve(nil)
        }
    }

    /// Starts delivering the unopened count for a topic to one JS subscription: the current count
    /// first, then each change, including 0 on logout or reset.
    @objc(registerUnopenedCountListener:topic:)
    public func registerUnopenedCountListener(subscriptionId: Double, topic: String?) {
        guard let inbox = requireInboxInstance() else { return }

        let task = Task { [weak self] in
            for await count in inbox.unopenedCount(topic: topic) {
                self?.sendUnopenedCountEvent(subscriptionId: subscriptionId, count: count)
            }
        }
        unopenedCountLock.lock()
        unopenedCountTasks[subscriptionId] = task
        unopenedCountLock.unlock()
    }

    @objc(unregisterUnopenedCountListener:)
    public func unregisterUnopenedCountListener(subscriptionId: Double) {
        unopenedCountLock.lock()
        let task = unopenedCountTasks.removeValue(forKey: subscriptionId)
        unopenedCountLock.unlock()
        task?.cancel()
    }

    @objc(markMessageOpened:)
    public func markMessageOpened(message: NSDictionary) {
        performInboxMessageAction(message: message) { inbox, inboxMessage in
            inbox.markMessageOpened(message: inboxMessage)
        }
    }

    @objc(markMessageUnopened:)
    public func markMessageUnopened(message: NSDictionary) {
        performInboxMessageAction(message: message) { inbox, inboxMessage in
            inbox.markMessageUnopened(message: inboxMessage)
        }
    }

    @objc(markMessageDeleted:)
    public func markMessageDeleted(message: NSDictionary) {
        performInboxMessageAction(message: message) { inbox, inboxMessage in
            inbox.markMessageDeleted(message: inboxMessage)
        }
    }

    @objc(trackMessageClicked:actionName:)
    public func trackMessageClicked(message: NSDictionary, actionName: String?) {
        performInboxMessageAction(message: message) { inbox, inboxMessage in
            inbox.trackMessageClicked(message: inboxMessage, actionName: actionName)
        }
    }

    // MARK: - Helper Methods

    // Clears the in-app event listener to prevent leaks when module is deallocated or invalidated
    func clearInAppEventListener() {
        ReactInAppEventListener.shared.clearEventEmitter()
    }

    /// Returns inbox instance if available, nil otherwise with error logging
    /// Note: Notification Inbox is only available after SDK is initialized
    private func requireInboxInstance() -> NotificationInbox? {
        guard MessagingInApp.shared.implementation != nil else {
            logger.error("Notification Inbox is not available. Ensure CustomerIO SDK is initialized.")
            return nil
        }
        return MessagingInApp.shared.inbox
    }

    /// Parses NSDictionary to InboxMessage with error logging
    private func parseInboxMessage(from dictionary: NSDictionary) -> InboxMessage? {
        guard let dict = dictionary as? [String: Any],
              let inboxMessage = InboxMessageFactory.fromDictionary(dict)
        else {
            logger.error("Invalid message data: \(dictionary)")
            return nil
        }
        return inboxMessage
    }

    /// Helper to validate inbox availability and message data before performing a message action
    /// Returns early if inbox is unavailable or message data is invalid
    private func performInboxMessageAction(
        message: NSDictionary,
        action: (NotificationInbox, InboxMessage) -> Void
    ) {
        guard let inbox = requireInboxInstance() else { return }
        guard let inboxMessage = parseInboxMessage(from: message) else { return }
        action(inbox, inboxMessage)
    }

    /// Sets up the inbox change listener to receive real-time updates.
    /// This method can be called multiple times safely and will only set up the listener once.
    /// Note: Inbox must be available (SDK initialized) before this can succeed.
    private func setupInboxChangeListener() {
        // Only set up once to avoid duplicate listeners
        guard messagesStreamTask == nil else {
            return
        }

        // Check if SDK is initialized before attempting setup
        guard let inbox = requireInboxInstance() else {
            return
        }

        // Consume messages stream asynchronously
        messagesStreamTask = Task { [weak self] in
            for await messages in inbox.messages(topic: nil) {
                guard let self else { return }

                // Emit messages to React Native
                let messagesArray = messages.map { $0.toDictionary() }
                let payload: [String: Any] = ["messages": messagesArray]
                self.sendInboxChangeEvent(data: payload)
            }
        }
    }

    private func clearUnopenedCountListeners() {
        unopenedCountLock.lock()
        let tasks = unopenedCountTasks.values
        unopenedCountTasks.removeAll()
        unopenedCountLock.unlock()
        tasks.forEach { $0.cancel() }
    }

    private func sendUnopenedCountEvent(subscriptionId: Double, count: Int) {
        guard let emitter = objcEventEmitter else {
            return
        }

        let selector = Selector(("emitOnInboxUnopenedCountChanged:"))
        guard emitter.responds(to: selector) else {
            return
        }
        let payload: [String: Any] = ["subscriptionId": subscriptionId, "count": count]
        _ = emitter.perform(selector, with: payload as NSDictionary)
    }

    private func rejectInboxNotAvailable(_ reject: RCTPromiseRejectBlock) {
        reject(
            "INBOX_NOT_AVAILABLE",
            "Notification Inbox is not available. Ensure CustomerIO SDK is initialized.",
            nil
        )
    }

    private func clearInboxChangeListener() {
        // Cancel the stream consumption task - this automatically cleans up the stream
        messagesStreamTask?.cancel()
        messagesStreamTask = nil
    }

    private func sendInboxChangeEvent(data: [String: Any]) {
        guard let emitter = objcEventEmitter else {
            return
        }

        let selector = Selector(("emitSubscribeToMessagesChanged:"))
        guard emitter.responds(to: selector) else {
            return
        }
        _ = emitter.perform(selector, with: data as NSDictionary)
    }

    // Send in-app event to React Native layer using ObjC event emitter
    private func sendEvent(body: [String: Any]) {
        guard let emitter = objcEventEmitter else {
            assertionFailure("NativeMessagingInApp: ObjC event emitter is nil, cannot send in-app event")
            return
        }

        // New architecture: use injected ObjC event emitter from TurboModule
        let selector = Selector(("emitOnInAppEventReceived:"))
        guard emitter.responds(to: selector) else {
            assertionFailure("ObjC event emitter does not respond to selector: emitOnInAppEventReceived:")
            return
        }
        _ = emitter.perform(selector, with: body as NSDictionary)
    }
}
