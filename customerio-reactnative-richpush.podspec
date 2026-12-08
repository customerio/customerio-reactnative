require "json"
require_relative "ios/cocoapods_swift_packages"

package = JSON.parse(File.read(File.join(__dir__, "package.json")))
customerio_ios_version = package["cioNativeiOSSdkVersion"].to_s.sub(/\A=\s*/, "")

# For a Notification Service Extension (rich push) in an app that builds its pods with CocoaPods:
#   target 'NotificationService' do
#     pod 'customerio-reactnative-richpush/apn', :path => '../node_modules/customerio-reactnative'  # or /fcm
#   end
# and for a push carousel's Notification Content Extension, whichever push provider the app uses:
#   target 'PushCarouselContentExtension' do
#     pod 'customerio-reactnative-richpush/carousel', :path => '../node_modules/customerio-reactnative'
#   end
# It links customerio-ios's MessagingPushAPN, MessagingPushFCM or MessagingPushCarousel product from its Swift
# package (no Customer.io pod) and compiles none of the React Native bridge, which an extension can't use. It
# registers itself, so it also works in a Podfile where only the extension uses CocoaPods.
Pod::Spec.new do |s|
  s.name         = "customerio-reactnative-richpush"
  s.version      = package["version"]
  s.summary      = package["description"]
  s.homepage     = package["homepage"]
  s.license      = package["license"]
  s.authors      = package["author"]
  s.platforms    = { :ios => respond_to?(:min_ios_version_supported, true) ? min_ios_version_supported : "15.1" }
  s.source       = { :git => "https://github.com/customerio/customerio-reactnative.git", :tag => "#{s.version}" }

  # Static even under `use_frameworks! :linkage => :dynamic`: a static pod passes its Swift package products on to
  # the extension that links it, while a dynamic framework built from this pod's one placeholder file would contain
  # none of customerio-ios. CUSTOMERIO_IOS_VERSION records the pin in the spec, so CocoaPods' incremental
  # installation regenerates the target when it changes.
  s.static_framework = true
  s.pod_target_xcconfig = { "CUSTOMERIO_IOS_VERSION" => customerio_ios_version }

  # As in 7.x: APN unless the Podfile names /fcm. Each subspec carries the placeholder source: CocoaPods refuses an
  # empty subspec, and creates an Xcode target only for a pod with sources.
  s.default_subspec = "apn"
  %w[apn fcm carousel].each do |name|
    s.subspec(name) { |ss| ss.source_files = "ios/richpush/*.{h,m}" }
  end

  CustomerIO::SwiftPackages.register(s.name,
    version: customerio_ios_version,
    products: [],
    subspecs: { "apn" => %w[MessagingPushAPN], "fcm" => %w[MessagingPushFCM], "carousel" => %w[MessagingPushCarousel] }
  )
end
