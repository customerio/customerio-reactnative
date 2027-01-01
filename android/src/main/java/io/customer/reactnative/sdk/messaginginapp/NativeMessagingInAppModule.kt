package io.customer.reactnative.sdk.messaginginapp

import android.app.Activity
import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReadableMap
import com.facebook.react.bridge.UiThreadUtil
import io.customer.messaginginapp.MessagingInAppModuleConfig
import io.customer.messaginginapp.ModuleMessagingInApp
import io.customer.messaginginapp.di.inAppMessaging
import io.customer.messaginginapp.gist.data.model.InboxMessage
import io.customer.messaginginapp.gist.data.model.response.InboxMessageFactory
import io.customer.messaginginapp.inbox.NotificationInbox
import io.customer.messaginginapp.inbox.NotificationInboxUnopenedCountListener
import io.customer.messaginginapp.type.ColorScheme
import io.customer.messaginginapp.type.ModalPresentation
import io.customer.messaginginapp.type.NotificationInboxAccessibilityLabels
import io.customer.reactnative.sdk.NativeCustomerIOMessagingInAppSpec
import io.customer.reactnative.sdk.constant.Keys
import io.customer.reactnative.sdk.extension.getTypedValue
import io.customer.reactnative.sdk.extension.toMap
import io.customer.sdk.CustomerIO
import io.customer.sdk.CustomerIOBuilder
import io.customer.sdk.core.di.SDKComponent
import io.customer.sdk.core.util.Logger

/**
 * React Native module implementation for Customer.io In-App Messaging Native SDK
 * using TurboModules with new architecture.
 */
class NativeMessagingInAppModule(
    reactContext: ReactApplicationContext,
) : NativeCustomerIOMessagingInAppSpec(reactContext) {
    private val logger: Logger = SDKComponent.logger
    private val inAppMessagingModule: ModuleMessagingInApp?
        get() = runCatching { CustomerIO.instance().inAppMessaging() }.getOrNull()

    private val inAppEventListener = ReactInAppEventListener.instance
    private val inboxChangeListener = ReactNotificationInboxChangeListener.instance
    private val inboxEventListener = ReactInboxEventListener.instance

    // Dedicated lock for inbox listener setup to avoid blocking other operations
    private val inboxListenerLock = Any()
    private var isInboxChangeListenerSetup = false

    // Unopened count listeners, one per JS subscription, by subscription id. Only touched on the
    // main thread, which the SDK requires for adding these listeners.
    private val unopenedCountListeners = mutableMapOf<Double, NotificationInboxUnopenedCountListener>()

    // Set as soon as React Native tears the module down. Listener cleanup runs later on the main
    // thread, so registrations and counts still queued there must not reach the released module.
    @Volatile
    private var isInvalidated = false

    /**
     * Returns NotificationInbox instance if available, null otherwise, logging error on failure.
     * Note: Notification Inbox is only available after SDK is initialized.
     */
    private fun requireInboxInstance(): NotificationInbox? {
        val inbox = inAppMessagingModule?.inbox()
        if (inbox == null) {
            logger.error("Notification Inbox is not available. Ensure CustomerIO SDK is initialized.")
        }
        return inbox
    }

    override fun initialize() {
        super.initialize()
        inAppEventListener.setEventEmitter { data ->
            emitOnInAppEventReceived(data)
        }
        // Note: Inbox change listener is set up lazily when inbox is first accessed via
        // setupInboxListener() and not here as Notification Inbox becomes available only after
        // CustomerIO.initialize() is called, which may not have happened yet at this point.
    }

    override fun invalidate() {
        isInvalidated = true
        inAppEventListener.clearEventEmitter()
        clearInboxChangeListener()
        clearUnopenedCountListeners()
        unregisterInboxEventListener()
        super.invalidate()
    }

    override fun dismissMessage() {
        inAppMessagingModule?.dismissMessage()
    }

    override fun pauseMessageDisplay() {
        requireInAppModule("pauseMessageDisplay")?.pauseMessageDisplay()
    }

    override fun resumeMessageDisplay() {
        requireInAppModule("resumeMessageDisplay")?.resumeMessageDisplay()
    }

    // Returns the in-app module, or null after logging that the call to [method] was ignored.
    private fun requireInAppModule(method: String): ModuleMessagingInApp? =
        inAppMessagingModule ?: run {
            logger.error(
                "In-app messaging is not available, so $method was ignored. " +
                    "Ensure CustomerIO SDK is initialized with the inApp configuration."
            )
            null
        }

    // Nullable like every other argument-taking override here, and for the same reason: Codegen
    // declares the parameter non-null, so a non-null Kotlin type would throw
    // `Intrinsics.checkNotNullParameter` before the body runs when JavaScript passes null — which
    // is what an untyped caller reading a stored theme sends on first launch.
    override fun setColorScheme(colorScheme: String?) {
        val resolved = colorSchemeFromRawValue(colorScheme)
        if (resolved == null) {
            // Leave the current scheme alone rather than resetting it to AUTO, so a bad value
            // cannot quietly undo a scheme the app set correctly earlier.
            logger.error(
                "Unrecognized in-app colorScheme '$colorScheme', expected one of auto, light, " +
                    "dark. Leaving the color scheme unchanged."
            )
            return
        }
        val module = inAppMessagingModule
        if (module == null) {
            // Reachable when the host calls this before CustomerIO.initialize, or without the
            // in-app module configured. Logged rather than ignored: the scheme is silently not
            // applied, and nothing else surfaces that.
            logger.error(
                "In-app messaging is not available, so the color scheme was not applied. " +
                    "Ensure CustomerIO SDK is initialized with the inApp configuration."
            )
            return
        }
        module.setColorScheme(resolved)
    }

    override fun setupInboxListener() {
        setupInboxChangeListener()
    }

    /**
     * Registers the native inbox event forwarder with the SDK and wires it to the React Native
     * event emitter. Called when a JS inbox event listener is registered.
     */
    override fun registerInboxEventListener() {
        inboxEventListener.setEventEmitter { data ->
            emitOnInboxEventReceived(data)
        }
        val module = inAppMessagingModule
        if (module == null) {
            // Without this the failure is invisible: the JS subscription reports success while the SDK
            // never forwards anything, so inbox callbacks silently never arrive. Matches the guidance
            // used by getMessages() for the same situation.
            logger.error(
                "Cannot register inbox event listener: in-app messaging is not available. " +
                    "Ensure CustomerIO SDK is initialized before registering the listener."
            )
            return
        }
        module.setInboxEventListener(inboxEventListener)
    }

    /**
     * Unregisters the native inbox event forwarder by installing a no-op listener (the native API is
     * non-null), restoring the SDK's default action handling. Called when the JS inbox event
     * listener is removed.
     */
    override fun unregisterInboxEventListener() {
        inAppMessagingModule?.setInboxEventListener(NoOpInboxEventListener)
        inboxEventListener.clearEventEmitter()
    }

    override fun getMessages(topic: String?, promise: Promise?) {
        try {
            val inbox = requireInboxInstance() ?: run {
                promise?.reject(
                    "INBOX_NOT_AVAILABLE",
                    "Notification Inbox is not available. Ensure CustomerIO SDK is initialized."
                )
                return
            }

            inbox.fetchMessages(topic) { result ->
                result.onSuccess { messages ->
                    val messagesArray = Arguments.createArray()
                    messages.forEach { message ->
                        messagesArray.pushMap(message.toWritableMap())
                    }
                    promise?.resolve(messagesArray)
                }.onFailure { error ->
                    promise?.reject(
                        "FETCH_FAILED",
                        error.localizedMessage ?: "Failed to fetch messages"
                    )
                }
            }
        } catch (e: Exception) {
            promise?.reject("FETCH_ERROR", e.localizedMessage ?: "Unknown error")
        }
    }

    override fun getTotalCount(topic: String?, promise: Promise?) {
        val inbox = requireInboxInstance() ?: return rejectInboxNotAvailable(promise)
        inbox.fetchTotalCount(topic) { count -> promise?.resolve(count) }
    }

    override fun getUnopenedCount(topic: String?, promise: Promise?) {
        val inbox = requireInboxInstance() ?: return rejectInboxNotAvailable(promise)
        inbox.fetchUnopenedCount(topic) { count -> promise?.resolve(count) }
    }

    /**
     * The native call updates local state before it returns, so the promise resolves right after
     * it and counts read afterwards are current. Server sync finishes in the background.
     */
    override fun markAllMessagesOpened(topic: String?, promise: Promise?) {
        val inbox = requireInboxInstance() ?: return rejectInboxNotAvailable(promise)
        inbox.markAllMessagesOpened(topic)
        promise?.resolve(null)
    }

    /**
     * Adds an unopened count listener for one JS subscription. The SDK calls it right away with the
     * current count, then on each change, including 0 on logout or reset.
     */
    override fun registerUnopenedCountListener(subscriptionId: Double, topic: String?) {
        UiThreadUtil.runOnUiThread {
            if (isInvalidated) return@runOnUiThread
            val inbox = requireInboxInstance() ?: return@runOnUiThread
            val listener = NotificationInboxUnopenedCountListener { count ->
                if (isInvalidated) return@NotificationInboxUnopenedCountListener
                emitOnInboxUnopenedCountChanged(
                    Arguments.createMap().apply {
                        putDouble("subscriptionId", subscriptionId)
                        putInt("count", count)
                    }
                )
            }
            unopenedCountListeners[subscriptionId] = listener
            inbox.addUnopenedCountListener(listener, topic)
        }
    }

    override fun unregisterUnopenedCountListener(subscriptionId: Double) {
        UiThreadUtil.runOnUiThread {
            val listener = unopenedCountListeners.remove(subscriptionId) ?: return@runOnUiThread
            requireInboxInstance()?.removeUnopenedCountListener(listener)
        }
    }

    private fun clearUnopenedCountListeners() {
        UiThreadUtil.runOnUiThread {
            val inbox = inAppMessagingModule?.inbox()
            unopenedCountListeners.values.forEach { inbox?.removeUnopenedCountListener(it) }
            unopenedCountListeners.clear()
        }
    }

    private fun rejectInboxNotAvailable(promise: Promise?) {
        promise?.reject(
            "INBOX_NOT_AVAILABLE",
            "Notification Inbox is not available. Ensure CustomerIO SDK is initialized."
        )
    }

    override fun markMessageOpened(message: ReadableMap?) {
        performInboxMessageAction(message) { inbox, inboxMessage ->
            inbox.markMessageOpened(inboxMessage)
        }
    }

    override fun markMessageUnopened(message: ReadableMap?) {
        performInboxMessageAction(message) { inbox, inboxMessage ->
            inbox.markMessageUnopened(inboxMessage)
        }
    }

    override fun markMessageDeleted(message: ReadableMap?) {
        performInboxMessageAction(message) { inbox, inboxMessage ->
            inbox.markMessageDeleted(inboxMessage)
        }
    }

    override fun trackMessageClicked(message: ReadableMap?, actionName: String?) {
        performInboxMessageAction(message) { inbox, inboxMessage ->
            inbox.trackMessageClicked(inboxMessage, actionName)
        }
    }

    /**
     * Sets up the inbox change listener to receive real-time updates.
     * This method can be called multiple times safely and will only set up the listener once.
     * Note: Inbox must be available (SDK initialized) before this can succeed.
     */
    private fun setupInboxChangeListener() {
        synchronized(inboxListenerLock) {
            // Only set up once to avoid duplicate listeners
            if (isInboxChangeListenerSetup) {
                return
            }

            val inbox = requireInboxInstance() ?: run {
                logger.debug("Inbox not available yet, skipping listener setup")
                return
            }

            inboxChangeListener.setEventEmitter(
                emitter = { data ->
                    emitSubscribeToMessagesChanged(data)
                }
            )
            inbox.addChangeListener(inboxChangeListener)
            isInboxChangeListenerSetup = true
            logger.debug("NotificationInboxChangeListener set up successfully")
        }
    }

    private fun clearInboxChangeListener() {
        synchronized(inboxListenerLock) {
            if (!isInboxChangeListenerSetup) {
                return
            }
            requireInboxInstance()?.removeChangeListener(inboxChangeListener)
            inboxChangeListener.clearEventEmitter()
            isInboxChangeListenerSetup = false
        }
    }

    /**
     * Helper to validate inbox instance and message data before performing a message action.
     * Returns early if inbox is unavailable or message data is invalid.
     */
    private fun performInboxMessageAction(
        message: ReadableMap?,
        action: (NotificationInbox, InboxMessage) -> Unit
    ) {
        val inbox = requireInboxInstance() ?: return
        val inboxMessage = InboxMessageFactory.fromMap(message.toMap()) ?: run {
            logger.error("Invalid message data: $message")
            return
        }
        action(inbox, inboxMessage)
    }

    companion object {
        internal const val NAME = "NativeCustomerIOMessagingInApp"

        /**
         * Adds InAppMessaging module to native Android SDK based on configuration provided by customer
         * app.
         *
         * @param builder CustomerIOBuilder instance to add InAppMessaging module
         * @param config Configuration provided by customer app for InAppMessaging module
         */
        internal fun addNativeModuleFromConfig(
            builder: CustomerIOBuilder,
            config: Map<String, Any>
        ) {
            // Site ID is optional with a public (pk_) key. Native in-app reads the key and region from the CustomerIO setup.
            val siteId = config.getTypedValue<String>(Keys.Config.SITE_ID)
            val configBuilder = if (siteId.isNullOrBlank()) {
                MessagingInAppModuleConfig.Builder()
            } else {
                MessagingInAppModuleConfig.Builder(siteId = siteId)
            }

            val module = ModuleMessagingInApp(
                configBuilder.apply {
                    setEventListener(eventListener = ReactInAppEventListener.instance)
                    colorSchemeFromConfig(config)?.let { colorScheme ->
                        setColorScheme(colorScheme)
                    }
                    config.getTypedValue<Boolean>(Keys.Config.MESSAGE_DISPLAY_PAUSED)?.let { paused ->
                        setMessageDisplayPaused(paused)
                    }
                    modalPresentationFromConfig(config)?.let { modalPresentation ->
                        setModalPresentation(modalPresentation)
                    }
                    inboxAccessibilityLabelsFromConfig(config)?.let { labels ->
                        setNotificationInboxAccessibilityLabels(labels)
                    }
                }.build(),
            )
            builder.addCustomerIOModule(module)
        }

        /**
         * Tells the SDK which activity is already resumed. React Native initializes the SDK after
         * its first activity resumed, so with [ModalPresentation.HOST_WINDOW] a modal would wait
         * for the next resume. Does nothing for the default presentation or when in-app is off.
         * Never throws: it runs after the SDK is up, and a failed seed only delays the first
         * modal to the next resume, so it must not fail initialization.
         */
        internal fun seedHostActivity(activity: Activity?) {
            if (activity == null) return
            runCatching { CustomerIO.instance().inAppMessaging().seedHostActivity(activity) }
                .onFailure { SDKComponent.logger.debug("Could not seed the host activity for in-app modals: ${it.message}") }
        }

        /**
         * Reads `android.modalPresentation`, or null when absent or unrecognized. Values match the
         * native enum names, the same contract as the push click behavior.
         */
        private fun modalPresentationFromConfig(config: Map<String, Any>): ModalPresentation? {
            val rawValue = config.getTypedValue<Map<String, Any>>(Keys.Config.ANDROID)
                ?.getTypedValue<String>(Keys.Config.MODAL_PRESENTATION)
                ?: return null

            return runCatching { enumValueOf<ModalPresentation>(rawValue) }.getOrNull().also { resolved ->
                if (resolved == null) {
                    SDKComponent.logger.error(
                        "Unrecognized in-app modalPresentation '$rawValue', expected one of " +
                            "ACTIVITY, HOST_WINDOW. Using the default."
                    )
                }
            }
        }

        /**
         * Maps the wrapper's `colorScheme` value onto the native [ColorScheme], or null when the
         * value is absent or unrecognized.
         *
         * The accepted values are lowercase because that is the wire contract the JavaScript
         * `CioColorScheme` enum serializes to and the one iOS already matches. Kept free of
         * logging so each caller can report a bad value in its own terms: at initialization an
         * unrecognized value falls back to AUTO, while the runtime setter leaves the scheme the
         * app already chose untouched.
         */
        internal fun colorSchemeFromRawValue(rawValue: String?): ColorScheme? = when (rawValue) {
            "auto" -> ColorScheme.AUTO
            "light" -> ColorScheme.LIGHT
            "dark" -> ColorScheme.DARK
            else -> null
        }

        private fun colorSchemeFromConfig(config: Map<String, Any>): ColorScheme? {
            // Absent is not a mistake — the SDK's own AUTO default stands — so only a value the
            // host actually provided is worth reporting.
            val rawValue = config.getTypedValue<String>(Keys.Config.COLOR_SCHEME) ?: return null

            return colorSchemeFromRawValue(rawValue).also { resolved ->
                if (resolved == null) {
                    SDKComponent.logger.error(
                        "Unrecognized in-app colorScheme '$rawValue', expected one of auto, " +
                            "light, dark. Falling back to the device appearance."
                    )
                }
            }
        }

        /**
         * Builds the host's inbox accessibility labels from the wrapper configuration, or null when
         * the app provided none — in which case the SDK keeps its default of emitting no labels at
         * all rather than falling back to English.
         *
         * `bellWithUnreadCount` arrives as a template string because the bridge carries data but not
         * functions; it is converted here into the `(Int) -> String` the native SDK expects. A
         * template without the placeholder is returned verbatim for every count; the JavaScript
         * layer warns about that case, where the developer can actually see it.
         */
        private fun inboxAccessibilityLabelsFromConfig(
            config: Map<String, Any>
        ): NotificationInboxAccessibilityLabels? {
            val labels = config.getTypedValue<Map<String, Any>>(
                Keys.Config.NOTIFICATION_INBOX_ACCESSIBILITY_LABELS
            ) ?: return null

            val unreadCountTemplate = labels.getTypedValue<String>(
                Keys.InboxAccessibilityLabels.BELL_WITH_UNREAD_COUNT
            )
            return NotificationInboxAccessibilityLabels(
                bell = labels.getTypedValue<String>(Keys.InboxAccessibilityLabels.BELL),
                bellWithUnreadCount = unreadCountTemplate?.let { template ->
                    { count: Int ->
                        template.replace(
                            Keys.InboxAccessibilityLabels.COUNT_PLACEHOLDER,
                            count.toString()
                        )
                    }
                },
                loadingIndicator = labels.getTypedValue<String>(
                    Keys.InboxAccessibilityLabels.LOADING_INDICATOR
                ),
                emptyState = labels.getTypedValue<String>(
                    Keys.InboxAccessibilityLabels.EMPTY_STATE
                )
            )
        }
    }
}
