require "json"

package = JSON.parse(File.read(File.join(__dir__, "package.json")))

# customerio-reactnative 8.x installs on iOS only through React Native's Swift Package Manager mode
# (`npx react-native spm`). This file stays because React Native's CLI config, Expo autolinking and
# React Native's SwiftPM autolinker only report an iOS library that has a podspec. Installing it with
# CocoaPods stops with the message below.
Pod::Spec.new do |s|
  s.name         = "customerio-reactnative"
  s.version      = package["version"]
  s.summary      = package["description"]
  s.homepage     = package["homepage"]
  s.license      = package["license"]
  s.authors      = package["author"]
  s.platforms    = { :ios => "15.0" }
  s.source       = { :git => "https://github.com/customerio/customerio-reactnative.git", :tag => "#{s.version}" }

  message = "customerio-reactnative #{package["version"]} supports only React Native's Swift Package Manager mode " \
    "on iOS. Run `npx react-native spm add --deintegrate` in your app, or stay on customerio-reactnative 7.x " \
    "to keep CocoaPods. Migration guide: https://github.com/customerio/customerio-reactnative/blob/main/docs/migrate-7-to-8.md"
  raise(defined?(Pod::Informative) ? Pod::Informative.new(message) : message)
end
