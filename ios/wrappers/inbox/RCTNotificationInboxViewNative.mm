#import "RCTNotificationInboxViewNative.h"

#import <CustomerIOReactNativeBridge/CustomerIOReactNativeBridge.h>

#import <React/RCTConversions.h>
#import <React/RCTFabricComponentsPlugins.h>
#import <react/renderer/components/RNCustomerIOSpec/ComponentDescriptors.h>
#import <react/renderer/components/RNCustomerIOSpec/EventEmitters.h>
#import <react/renderer/components/RNCustomerIOSpec/Props.h>
#import <react/renderer/components/RNCustomerIOSpec/RCTComponentViewHelpers.h>
#import <react/renderer/components/RNCustomerIOSpec/ShadowNodes.h>

using namespace facebook::react;

/// New-architecture React Native view hosting the SwiftUI NotificationInboxView (message list).
/// This view emits no events; message actions flow through the existing global InboxEventListener.
@interface RCTNotificationInboxViewNative () <RCTNotificationInboxViewNativeViewProtocol>
@property(nonatomic, strong) id<CIORNInboxHostViewBridge> bridge;
@end

@implementation RCTNotificationInboxViewNative

- (void)assertBridgeAvailable:(NSString *)context {
  NSAssert(self.bridge != nil, @"Bridge is nil when %@", context);
}

- (instancetype)init {
  return [self initWithFrame:CGRectZero];
}

- (instancetype)initWithFrame:(CGRect)frame {
  if (self = [super initWithFrame:frame]) {
    _props = NotificationInboxViewNativeShadowNode::defaultSharedProps();

    Class bridgeClass = NSClassFromString(@"ReactNotificationInboxView");
    NSAssert(bridgeClass == nil || [bridgeClass conformsToProtocol:@protocol(CIORNInboxHostViewBridge)],
             @"ReactNotificationInboxView does not conform to CIORNInboxHostViewBridge");
    if (bridgeClass) {
      self.bridge = [[bridgeClass alloc] initWithContainerView:self];
      [self assertBridgeAvailable:@"creating ReactNotificationInboxView bridge instance"];
      [self.bridge setEventEmitter:self];
    }
  }
  return self;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  [self assertBridgeAvailable:@"during layoutSubviews"];
  [self.bridge updateLayout:[NSValue valueWithCGRect:self.bounds]];
}

// Containment can only happen once the view is in a window: React Native creates component views
// before mounting them, so at init there is no parent view controller to attach the host to. The list
// presents nothing, but containment is what gives the hosted SwiftUI a correct trait/safe-area chain
// and lifecycle callbacks.
- (void)didMoveToWindow {
  [super didMoveToWindow];
  [self assertBridgeAvailable:@"during didMoveToWindow"];
  if (self.window != nil) {
    [self.bridge attachToParentViewController];
  } else {
    [self.bridge detachFromParentViewController];
  }
}

- (void)prepareForRecycle {
  [super prepareForRecycle];
  [self assertBridgeAvailable:@"during prepareForRecycle"];
  [self.bridge prepareForRecycle];
}

+ (ComponentDescriptorProvider)componentDescriptorProvider {
  return concreteComponentDescriptorProvider<NotificationInboxViewNativeComponentDescriptor>();
}

@end

Class<RCTComponentViewProtocol> NotificationInboxViewNativeCls(void) {
  return RCTNotificationInboxViewNative.class;
}
