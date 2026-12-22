# Adds the push carousel's Notification Content Extension to a React Native template app that builds its pods with
# CocoaPods, the way docs/push-carousels.md sets it up: MessagingPushCarousel comes from customerio-ios's Swift package,
# and the Podfile has no entry for the extension. The view controller and Info.plist are the example app's.
#
# Usage: ruby scripts/add_ios_push_carousel_extension.rb <app root> <app name>
# Needs the xcodeproj gem (CocoaPods brings it).

require 'fileutils'
require 'json'
require 'xcodeproj'

app_root, app_name = ARGV
abort("usage: #{$PROGRAM_NAME} <app root> <app name>") unless app_root && app_name
name = 'PushCarouselContentExtension'
ios = File.join(File.expand_path(app_root), 'ios')
source = File.expand_path("../example/ios/#{name}", __dir__)
files = %w[NotificationViewController.swift Info.plist]
FileUtils.mkdir_p(File.join(ios, name))
files.each { |file| FileUtils.cp(File.join(source, file), File.join(ios, name)) }

project = Xcodeproj::Project.open(File.join(ios, "#{app_name}.xcodeproj"))
app_target = project.targets.find { |t| t.name == app_name } || abort("no target #{app_name}")
extension = project.new_target(:app_extension, name, :ios, '15.1')
group = project.main_group.new_group(name, name)
extension.add_file_references([group.new_file('NotificationViewController.swift')])
group.new_file('Info.plist')
extension.build_configurations.each do |config|
  config.build_settings.merge!(
    'PRODUCT_BUNDLE_IDENTIFIER' => "org.reactjs.native.example.#{app_name}.#{name}",
    'PRODUCT_NAME' => '$(TARGET_NAME)',
    'GENERATE_INFOPLIST_FILE' => 'YES',
    'INFOPLIST_FILE' => "#{name}/Info.plist",
    'INFOPLIST_KEY_CFBundleDisplayName' => name,
    'MARKETING_VERSION' => '1.0',
    'CURRENT_PROJECT_VERSION' => '1',
    'SWIFT_VERSION' => '5.0',
    'SKIP_INSTALL' => 'YES',
    'TARGETED_DEVICE_FAMILY' => '1,2'
  )
end

sdk = JSON.parse(File.read(File.join(app_root, 'node_modules/customerio-reactnative/package.json')))
package = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
package.repositoryURL = 'https://github.com/customerio/customerio-ios.git'
package.requirement = { 'kind' => 'upToNextMajorVersion',
                        'minimumVersion' => "#{sdk.fetch('cioNativeiOSSdkVersion')[/\d+/]}.0.0" }
project.root_object.package_references << package
product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
product.package = package
product.product_name = 'MessagingPushCarousel'
extension.package_product_dependencies << product
build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
build_file.product_ref = product
extension.frameworks_build_phase.files << build_file

embed = app_target.copy_files_build_phases.find { |phase| phase.dst_subfolder_spec == '13' } ||
        app_target.new_copy_files_build_phase('Embed Foundation Extensions').tap { |phase| phase.dst_subfolder_spec = '13' }
embed.add_file_reference(extension.product_reference).settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
app_target.add_dependency(extension)
project.save
puts "Added #{name} to #{app_name}"
