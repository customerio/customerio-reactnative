# Adds an APN Notification Service Extension (rich push) to a React Native template app that builds its pods with
# CocoaPods, wired the way 7.x Podfiles wire it: an extension target embedded in the app, and a Podfile block that
# installs customerio-reactnative-richpush/apn into it.
#
# Usage: ruby scripts/add_ios_notification_service_extension.rb <app root> <app name>
# Needs the xcodeproj gem (CocoaPods brings it).

require 'fileutils'
require 'xcodeproj'

app_root, app_name = ARGV
abort("usage: #{$PROGRAM_NAME} <app root> <app name>") unless app_root && app_name
ios = File.join(File.expand_path(app_root), 'ios')
dir = File.join(ios, 'NotificationService')
FileUtils.mkdir_p(dir)

File.write(File.join(dir, 'NotificationService.swift'), <<~SWIFT)
  import UserNotifications
  import CioMessagingPushAPN

  class NotificationService: UNNotificationServiceExtension {
    override func didReceive(_ request: UNNotificationRequest,
                             withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
      MessagingPushAPN.initializeForExtension(
        withConfig: MessagingPushConfigBuilder(cdpApiKey: "template-host").build()
      )
      var delivered = false
      let deliver: (UNNotificationContent) -> Void = { content in
        guard !delivered else { return }
        delivered = true
        contentHandler(content)
      }
      if !MessagingPush.shared.didReceive(request, withContentHandler: deliver) {
        deliver(request.content)
      }
    }

    override func serviceExtensionTimeWillExpire() {
      MessagingPush.shared.serviceExtensionTimeWillExpire()
    }
  }
SWIFT

File.write(File.join(dir, 'Info.plist'), <<~PLIST)
  <?xml version="1.0" encoding="UTF-8"?>
  <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
  <plist version="1.0">
  <dict>
    <key>CFBundleDisplayName</key><string>NotificationService</string>
    <key>CFBundleExecutable</key><string>$(EXECUTABLE_NAME)</string>
    <key>CFBundleIdentifier</key><string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>$(PRODUCT_NAME)</string>
    <key>CFBundlePackageType</key><string>$(PRODUCT_BUNDLE_PACKAGE_TYPE)</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>NSExtension</key>
    <dict>
      <key>NSExtensionPointIdentifier</key><string>com.apple.usernotifications.service</string>
      <key>NSExtensionPrincipalClass</key><string>$(PRODUCT_MODULE_NAME).NotificationService</string>
    </dict>
  </dict>
  </plist>
PLIST

project = Xcodeproj::Project.open(File.join(ios, "#{app_name}.xcodeproj"))
app_target = project.targets.find { |t| t.name == app_name } || abort("no target #{app_name}")
unless project.targets.any? { |t| t.name == 'NotificationService' }
  extension = project.new_target(:app_extension, 'NotificationService', :ios, '15.1')
  group = project.main_group.new_group('NotificationService', 'NotificationService')
  extension.add_file_references([group.new_file('NotificationService.swift')])
  group.new_file('Info.plist')
  extension.build_configurations.each do |config|
    config.build_settings.merge!(
      'PRODUCT_BUNDLE_IDENTIFIER' => "org.reactjs.native.example.#{app_name}.NotificationService",
      'PRODUCT_NAME' => '$(TARGET_NAME)',
      'INFOPLIST_FILE' => 'NotificationService/Info.plist',
      'SWIFT_VERSION' => '5.0',
      'IPHONEOS_DEPLOYMENT_TARGET' => '15.1',
      'SKIP_INSTALL' => 'YES',
      'TARGETED_DEVICE_FAMILY' => '1,2',
      'LD_RUNPATH_SEARCH_PATHS' => '$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks'
    )
  end
  embed = app_target.copy_files_build_phases.find { |phase| phase.dst_subfolder_spec == '13' } ||
          app_target.new_copy_files_build_phase('Embed Foundation Extensions').tap { |phase| phase.dst_subfolder_spec = '13' }
  embed.add_file_reference(extension.product_reference).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
  app_target.add_dependency(extension)
  project.save
end

podfile = File.join(ios, 'Podfile')
text = File.read(podfile)
unless text.include?("target 'NotificationService'")
  File.write(podfile, text + <<~RUBY)

    target 'NotificationService' do
      pod 'customerio-reactnative-richpush/apn', :path => '../node_modules/customerio-reactnative'
    end
  RUBY
end
puts "Added NotificationService to #{app_name}"
