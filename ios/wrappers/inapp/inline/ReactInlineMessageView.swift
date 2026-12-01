import CioMessagingInApp
#if canImport(CustomerIOReactNativeBridge)
// A separate module in SwiftPM mode; under CocoaPods the protocols come from this pod's own module.
import CustomerIOReactNativeBridge
#endif
import Foundation
import UIKit

/// React Native wrapper for inline message display with content view lifecycle management.
///
/// `RCTInlineMessageNative` finds this class by name and calls it through
/// `CIORNInlineMessageViewBridge`, which keeps the two sides' method signatures in step.
@objc(ReactInlineMessageView)
final class ReactInlineMessageView: NSObject, CIORNInlineMessageViewBridge {
    private weak var eventEmitter: AnyObject?
    private let contentView: InlineMessageBridgeView = .init()

    @objc
    init(containerView: UIView) {
        super.init()
        contentView.attachToParent(parent: containerView, delegate: self)
    }

    @objc
    func setEventEmitter(_ eventEmitter: NSObject?) {
        self.eventEmitter = eventEmitter
    }

    @objc
    func setElementId(_ elementId: String) {
        // Set element ID on the prepared content view
        contentView.elementId = elementId
    }

    @objc
    func setupForReuse() {
        contentView.onViewAttached()
    }

    @objc
    func prepareForRecycle() {
        // Remove content view for reuse, cleaning up observers and releasing resources
        contentView.onViewDetached()
    }

    @objc
    func updateLayout(_ boundsValue: NSValue) {
        let bounds = boundsValue.cgRectValue
        contentView.frame = bounds
        contentView.setNeedsLayout()
        contentView.layoutIfNeeded()
    }

    // MARK: - Event Emission Helper

    private func emitEvent(_ selectorName: String, payload: [String: Any?]) {
        guard let emitter = eventEmitter else {
            assertionFailure("Event emitter is nil when trying to emit \(selectorName)")
            return
        }

        let selector = Selector((selectorName))
        guard emitter.responds(to: selector) else {
            assertionFailure("Event emitter does not respond to selector: \(selectorName)")
            return
        }

        _ = emitter.perform(selector, with: payload as NSDictionary)
    }

    private func sendOnSizeChangeEvent(width: Double = 0, height: Double) {
        let duration = 200.0
        var payload: [String: Any] = [
            "height": height,
            "duration": duration
        ]

        // Only include positive width values as rendering requires valid width to calculate layout size
        if width > 0 {
            payload["width"] = width
        }

        emitEvent("emitOnSizeChangeEvent:", payload: payload)
    }

    private func sendOnStateChangeEvent(state: InlineInAppMessageStateEvent) {
        let payload: [String: Any] = [
            "state": state.stringValue
        ]

        emitEvent("emitOnStateChangeEvent:", payload: payload)
    }
}

extension ReactInlineMessageView: InlineMessageBridgeViewDelegate {
    func onActionClick(message: InAppMessage, actionValue: String, actionName: String) -> Bool {
        let payload: [String: Any?] = [
            "message": [
                "messageId": message.messageId,
                "deliveryId": message.deliveryId,
                "elementId": message.elementId
            ],
            "actionValue": actionValue,
            "actionName": actionName
        ]

        emitEvent("emitOnActionClickEvent:", payload: payload)
        return true
    }

    func onMessageSizeChanged(width: CGFloat, height: CGFloat) {
        sendOnSizeChangeEvent(width: width, height: height)
    }

    func onNoMessageToDisplay() {
        sendOnStateChangeEvent(state: .noMessageToDisplay)
    }

    func onStartLoading(onComplete: @escaping () -> Void) {
        sendOnStateChangeEvent(state: .loadingStarted)
        onComplete()
    }

    func onFinishLoading() {
        sendOnStateChangeEvent(state: .loadingFinished)
    }
}
