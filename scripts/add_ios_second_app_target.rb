# Adds a second app target to a React Native template app on CocoaPods, with different 7.x subspecs than the
# first, and a shared scheme that builds both. CocoaPods then builds two static variants of
# customerio-reactnative in one build, which must not write to the same place.
#
# Usage: ruby scripts/add_ios_second_app_target.rb <app root> <app name>
# The first target gets `customerio-reactnative/location`, the second (`<app name>Two`)
# `customerio-reactnative/liveactivities`; the shared scheme is `<app name>Both`. Needs the xcodeproj gem.

require 'xcodeproj'

app_root, app_name = ARGV
abort("usage: #{$PROGRAM_NAME} <app root> <app name>") unless app_root && app_name
ios = File.join(File.expand_path(app_root), 'ios')
second_name = "#{app_name}Two"
project_path = File.join(ios, "#{app_name}.xcodeproj")
project = Xcodeproj::Project.open(project_path)
first = project.targets.find { |t| t.name == app_name } || abort("no target #{app_name}")

second = project.targets.find { |t| t.name == second_name }
unless second
  second = project.new_target(:application, second_name, :ios, '15.1')
  second.build_configurations.each do |config|
    config.build_settings = first.build_configuration_list[config.name].build_settings.dup
    config.build_settings['PRODUCT_NAME'] = second_name
    config.build_settings['PRODUCT_BUNDLE_IDENTIFIER'] = "org.reactjs.native.example.#{second_name}"
  end
  second.add_file_references(first.source_build_phase.files_references)
  project.save
end

scheme = Xcodeproj::XCScheme.new
[first, second].each { |target| scheme.add_build_target(target) }
scheme.set_launch_target(first)
scheme.save_as(project_path, "#{app_name}Both", true)

podfile = File.join(ios, 'Podfile')
text = File.read(podfile)
unless text.include?("target '#{second_name}'")
  text.sub!(/(  config = use_native_modules!)/) do
    "  pod 'customerio-reactnative/location', :path => '../node_modules/customerio-reactnative'\n#{Regexp.last_match(1)}"
  end
  text << <<~RUBY

    target '#{second_name}' do
      pod 'customerio-reactnative/liveactivities', :path => '../node_modules/customerio-reactnative'
      two = use_native_modules!
      use_react_native!(:path => two[:reactNativePath], :app_path => "\#{Pod::Config.instance.installation_root}/..")
    end
  RUBY
  File.write(podfile, text)
end
puts "Added #{second_name} and the #{app_name}Both scheme to #{app_name}"
