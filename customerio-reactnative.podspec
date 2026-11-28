require "json"
require_relative "ios/cocoapods_swift_packages"

package = JSON.parse(File.read(File.join(__dir__, "package.json")))

# For apps that build their pods with CocoaPods (bare React Native apps on CocoaPods, Expo apps on EAS Build).
# customerio-ios comes from its Swift package (ios/cocoapods_swift_packages.rb), never from a pod. React Native's
# Swift Package Manager mode doesn't use this file: spm/autolinking-plugin.js generates the package there.
Pod::Spec.new do |s|
  s.name         = "customerio-reactnative"
  s.version      = package["version"]
  s.summary      = package["description"]
  s.homepage     = package["homepage"]
  s.license      = package["license"]
  s.authors      = package["author"]

  s.platforms    = { :ios => min_ios_version_supported }
  s.source       = { :git => "https://github.com/customerio/customerio-reactnative.git", :tag => "#{s.version}" }

  # Swift 5 language mode, as in the SwiftPM package (spm/autolinking-plugin.js).
  s.swift_version = "5.0"

  install_modules_dependencies(s)

  # Optional modules: Podfile globals (`$customerio_location_enabled = true` before the targets) or the
  # android/gradle.properties next to the app's package.json. The 7.x subspecs below turn their module on as well.
  app_root = CustomerIO::SwiftPackages.app_root(Pod::Config.instance.installation_root.to_s)
  switches = CustomerIO::SwiftPackages.module_switches(__dir__, app_root)
  products = %w[DataPipelines MessagingInApp MessagingInbox MessagingPushAPN MessagingPushFCM CioFirebaseWrapper]
  defines = []
  if switches["location"]
    products << "Location"
    defines << "-DCIO_LOCATION_ENABLED"
  end
  if switches["geofence"]
    products << "LocationGeofence"
    defines << "-DCIO_GEOFENCE_ENABLED"
  end
  if switches["liveActivities"]
    products += %w[LiveActivities LiveActivities_Attributes LiveActivities_Templates]
    defines << "-DCIO_LIVEACTIVITIES_ENABLED"
  end

  # Appended to what install_modules_dependencies set. The search path lets the .mm files import
  # <CustomerIOReactNativeBridge/...>, a separate module only in SwiftPM mode.
  xcconfig = (s.attributes_hash["pod_target_xcconfig"] || {}).dup
  xcconfig["HEADER_SEARCH_PATHS"] = [xcconfig["HEADER_SEARCH_PATHS"] || "$(inherited)", "\"${PODS_TARGET_SRCROOT}/ios/bridge/include\""].join(" ")
  xcconfig["OTHER_SWIFT_FLAGS"] = ([xcconfig["OTHER_SWIFT_FLAGS"] || "$(inherited)"] + defines).join(" ")
  s.pod_target_xcconfig = xcconfig

  # The bridge lives in `core`, which every other subspec depends on: CocoaPods leaves the root spec's own files
  # out when a Podfile names only a subspec (a 7.x `pod 'customerio-reactnative/apn'` before autolinking).
  # `core` is also the default, so a plain `pod 'customerio-reactnative'` (what autolinking adds) turns no module on.
  # (`default_subspecs = :none` would leave the bridge out, and CocoaPods 1.17 crashes on it when a pod has two
  # variants, such as two app targets with different linkage.)
  s.default_subspec = "core"
  s.subspec "core" do |ss|
    ss.source_files = "ios/wrappers/**/*.{h,m,mm,swift}", "ios/bridge/**/*.{h,m}"
    # Only the view-bridge protocols are public: Swift sees them through the pod's own module.
    ss.public_header_files = "ios/bridge/include/**/*.h"
  end
  # 7.x subspecs, kept so 7.x Podfiles install unchanged.
  {
    "location" => "-DCIO_LOCATION_ENABLED",
    "geofence" => "-DCIO_GEOFENCE_ENABLED -DCIO_LOCATION_ENABLED",
    "liveactivities" => "-DCIO_LIVEACTIVITIES_ENABLED",
    "nopush" => nil,
    "apn" => nil,
    "fcm" => nil,
    "fcm-core" => nil,
  }.each do |name, subspec_defines|
    s.subspec name do |ss|
      ss.dependency "customerio-reactnative/core"
      ss.pod_target_xcconfig = { "OTHER_SWIFT_FLAGS" => "$(inherited) #{subspec_defines}" } if subspec_defines
    end
  end

  customerio_ios_version = package["cioNativeiOSSdkVersion"].to_s.sub(/\A=\s*/, "")
  CustomerIO::SwiftPackages.register(s,
    version: customerio_ios_version,
    products: products,
    subspecs: {
      "location" => %w[Location],
      "geofence" => %w[Location LocationGeofence],
      "liveactivities" => %w[LiveActivities LiveActivities_Attributes LiveActivities_Templates],
    },
    # 7.x's `fcm` brought FirebaseMessaging; the others need no Firebase (fcm-core uses the app's own).
    firebase_subspecs: %w[fcm],
    notes: {
      "location" => "still works but is deprecated: set `$customerio_location_enabled = true` at the top of your Podfile instead.",
      "geofence" => "still works but is deprecated: set `$customerio_geofence_enabled = true` at the top of your Podfile instead.",
      "liveactivities" => "still works but is deprecated: set `$customerio_live_activities_enabled = true` at the top of your Podfile instead.",
      "apn" => "is no longer needed: both push providers are always linked. Use `pod 'customerio-reactnative'`, or let autolinking add it.",
      "nopush" => "is no longer needed: both push providers are always linked. Use `pod 'customerio-reactnative'`, or let autolinking add it.",
      "fcm-core" => "is no longer needed: both push providers are always linked, and FirebaseMessaging comes from your app. Use `pod 'customerio-reactnative'`.",
    }
  )

  # customerio-reactnative-richpush, for a Notification Service Extension:
  #   pod 'customerio-reactnative-richpush/apn', :path => '../node_modules/customerio-reactnative'  # or /fcm
  # Its podspec is JSON so that React Native's and Expo's autolinking, which take the first `*.podspec` in a package
  # folder not named customerio-reactnative, never pick it for the app; CocoaPods still finds it from that `:path`
  # line. JSON can't run code, so this podspec, which every React Native app installs, registers it. It sets
  # `static_framework`: a static pod passes its Swift package products on to the extension that links it, while a
  # dynamic framework built from its one placeholder file would contain none of customerio-ios. scripts/update-version.sh
  # keeps its version in step with package.json.
  CustomerIO::SwiftPackages.register("customerio-reactnative-richpush",
    version: customerio_ios_version,
    products: [],
    subspecs: { "apn" => %w[MessagingPushAPN], "fcm" => %w[MessagingPushFCM] }
  )
end
