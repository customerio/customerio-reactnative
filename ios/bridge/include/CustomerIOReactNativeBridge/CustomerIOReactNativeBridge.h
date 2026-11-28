#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Contracts between the Objective-C++ Fabric component views and the Swift classes that do their work.
//
// Swift Package Manager cannot compile Swift and Objective-C++ in one target, and the Objective-C++
// target cannot see the Swift target's generated header. Both targets depend on this pure Objective-C
// target instead: each Swift class conforms to its protocol and the component view holds it by the
// protocol, so a renamed or retyped method fails the build rather than a selector lookup at runtime.
// The component view still finds the Swift class by name (`NSClassFromString`), because the class
// lives in a module the Objective-C++ target does not import.

/// Shared by every Swift class that hosts content inside a Fabric component view.
@protocol CIORNHostedViewBridge <NSObject>

/// Creates the bridge and adds its content to `containerView`, the component view.
- (instancetype)initWithContainerView:(UIView *)containerView;

/// Called from the component view's `layoutSubviews` with its bounds as a `CGRect` value.
- (void)updateLayout:(NSValue *)boundsValue;

/// Called when Fabric recycles the component view.
- (void)prepareForRecycle;

@end

/// `ReactInlineMessageView` behind `InlineMessageNative`.
@protocol CIORNInlineMessageViewBridge <CIORNHostedViewBridge>

/// The component view that receives events; held weakly by the bridge.
- (void)setEventEmitter:(nullable NSObject *)eventEmitter;

- (void)setElementId:(NSString *)elementId;

/// Called on every props update, before the changed props are applied.
- (void)setupForReuse;

@end

/// `ReactNotificationInboxView` and `ReactNotificationInboxBellView` behind the inbox components.
@protocol CIORNInboxHostViewBridge <CIORNHostedViewBridge>

/// Called once the component view is in a window, so the hosting controller can join the
/// view-controller hierarchy.
- (void)attachToParentViewController;

- (void)detachFromParentViewController;

@end

/// `ReactNotificationInboxBellView`, the inbox view that sends events (taps).
@protocol CIORNInboxBellViewBridge <CIORNInboxHostViewBridge>

/// The component view that receives events; held weakly by the bridge.
- (void)setEventEmitter:(nullable NSObject *)eventEmitter;

@end

NS_ASSUME_NONNULL_END
