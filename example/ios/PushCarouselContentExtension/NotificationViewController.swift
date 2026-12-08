import CioMessagingPushCarousel

class NotificationViewController: PushCarouselViewController {
  // The same App Group the app and the Notification Service Extension pass to `appGroupId`.
  override var appGroupId: String? { "group.io.customer.ami.cio" }
}
