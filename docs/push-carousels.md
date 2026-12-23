# Push carousels

A push carousel is one push with 2 to 5 cards. Each card has an image, and can have a title, a subtitle and its own
link. People expand the notification, move between the cards, and tap one to open its link, or the push's link when the
card has none.

A carousel push also carries an ordinary title, body, image and link. That ordinary push shows instead on older SDK
versions, in iOS apps without the extension below, and when fewer than two of the card images load.

## Android

Nothing to add. The SDK draws the carousel in the expanded notification.

## iOS

iOS draws a carousel in a Notification Content Extension that you add to your app. Set up
[rich push](https://customer.io/docs/sdk/react-native/rich-push/) first: its Notification Service Extension downloads
the card images.

1. In Xcode, add a **Notification Content Extension** target (**File > New > Target**). These steps call it
   `PushCarouselContentExtension`. Set its **Minimum Deployments** to match your app's, and delete the
   `MainInterface.storyboard` file the template adds.
2. Replace the target's `NotificationViewController.swift`:

   ```swift
   import CioMessagingPushCarousel

   class NotificationViewController: PushCarouselViewController {
     override var appGroupId: String? { "group.com.example.app.cio" }
   }
   ```

3. Replace the `NSExtension` entry in the target's `Info.plist`:

   ```xml
   <key>NSExtension</key>
   <dict>
     <key>NSExtensionAttributes</key>
     <dict>
       <key>UNNotificationExtensionCategory</key>
       <string>io.customer.push.carousel.v1</string>
       <key>UNNotificationExtensionDefaultContentHidden</key>
       <true/>
       <key>UNNotificationExtensionInitialContentSizeRatio</key>
       <real>0.7</real>
       <key>UNNotificationExtensionUserInteractionEnabled</key>
       <true/>
     </dict>
     <key>NSExtensionPointIdentifier</key>
     <string>com.apple.usernotifications.content-extension</string>
     <key>NSExtensionPrincipalClass</key>
     <string>$(PRODUCT_MODULE_NAME).NotificationViewController</string>
   </dict>
   ```

4. Add customerio-ios's Swift package to the extension. In Xcode, open **File > Add Package Dependencies**, enter
   `https://github.com/customerio/customerio-ios.git`, choose **Up to Next Major Version** from the major version of
   the `cioNativeiOSSdkVersion` in `node_modules/customerio-reactnative/package.json` (for example `5.0.0`), and add
   **MessagingPushCarousel** to the extension target only. If your project already has the package, for example for
   another extension, add the product in the new target's **General > Frameworks and Libraries** instead.

   This step is the same with CocoaPods and in Swift Package Manager mode, and with APN and FCM. The extension needs no
   entry in your `Podfile`.

5. Add one App Group to the app, the Notification Service Extension and the new extension (**Signing &
   Capabilities > App Groups**). If you already set an App Group for rich push, use that one. Use the same group in
   the view controller above, and pass it to the `MessagingPushConfigBuilder` where push initializes, both in the
   app's `AppDelegate` and in the Notification Service Extension:

   ```swift
   .appGroupId("group.com.example.app.cio")
   ```

   The extension uses the App Group to tell the app which card was tapped. Without it, carousels show as the ordinary
   push and the extension logs what to fix.

People need to open your app once after updating it before carousels show.

The SDK registers the carousel's notification category (`io.customer.push.carousel.v1`) when push initializes, and keeps
the categories your app already set. If your app sets its categories later, for example through a local notifications
library, include `io.customer.push.carousel.v1` in that set, because setting categories replaces all of them.

## Card taps

The SDK opens the tapped card's link and reports *Opened* with the card's id. You don't need to add any code.

In an iOS app that uses only the AppDelegate lifecycle, push links don't reach JavaScript when the app was closed. The
[workaround for that](https://customer.io/docs/integrations/sdk/react-native/getting-started/troubleshooting/#troubleshoot-ios-deep-links)
only knows the push's own link, so it can't open the card's. Apps on the UIScene lifecycle with the SDK's
[scene routing](https://customer.io/docs/integrations/sdk/react-native/push-notifications/deep-links/#deep-links-uiscene)
get the card's link.

If your iOS app turns off `autoTrackPushEvents` and reports opens itself,
`CustomerIO.pushMessaging.trackNotificationResponseReceived` reports a card tap as an ordinary open, without the card.
To report the card, handle the response in Swift with `pushCarouselSelection` and `trackCarouselCardOpened`, as in
[Handle card taps yourself](https://customer.io/docs/integrations/sdk/ios/push/push-carousel/#handle-card-taps).
