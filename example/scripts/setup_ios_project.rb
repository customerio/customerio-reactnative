# Prepares example/ios/SampleApp.xcodeproj for one push provider.
#
# Usage, from example/:
#   bundle exec ruby scripts/setup_ios_project.rb apn|fcm [--fresh]
#   bundle exec ruby scripts/setup_ios_project.rb --save-tracked
#
# The committed project is ios/SampleApp.xcodeproj.tracked, which already carries React Native's
# Swift Package Manager setup (`npx react-native spm add`). The working project,
# ios/SampleApp.xcodeproj, is gitignored: this script copies the tracked one there (when it is
# missing, or always with --fresh) and adds what differs per push provider:
#
# - each target's xcconfig and the app's GoogleService-Info.plist for the provider, and the provider in
#   android/gradle.properties (customerio_push_provider), which the wrapper's SwiftPM plugin links;
# - customerio-ios for the three app extensions, which React Native's packages don't reach:
#   MessagingPushAPN or MessagingPushFCM for the Notification Service Extension, MessagingPushCarousel
#   for the push carousel's content extension, and the Live Activity products for the widget, Up to
#   Next Major from the major version of package.json cioNativeiOSSdkVersion, which the wrapper's
#   own Swift package pins exactly;
# - Firebase Messaging for the FCM app. The APN app gets no Firebase.
#
# Running it again replaces those packages rather than adding them twice. Afterwards run
# `npx react-native spm update` to generate React Native's Swift packages.
#
# --save-tracked copies the working project back to the tracked one without the packages above, to
# commit a change made in Xcode.
#
# Customers add the same packages in Xcode (File > Add Package Dependencies); see
# docs/migrate-7-to-8.md.

require 'fileutils'
require 'json'
require 'xcodeproj'

PROVIDERS = %w[apn fcm].freeze
CUSTOMERIO_IOS_URL = 'https://github.com/customerio/customerio-ios.git'.freeze
FIREBASE_URL = 'https://github.com/firebase/firebase-ios-sdk.git'.freeze
# FirebaseMessaging 12.19.0 is the first with the Firebase Installation ID API the FID scheme uses.
FIREBASE_MINIMUM_VERSION = '13.2.0'.freeze
PROVIDER_PACKAGE_URLS = [CUSTOMERIO_IOS_URL, FIREBASE_URL].freeze

APP_TARGET = 'SampleApp'.freeze
NSE_TARGET = 'NotificationServiceExtension'.freeze
WIDGET_TARGET = 'LiveActivityWidget'.freeze
CAROUSEL_TARGET = 'PushCarouselContentExtension'.freeze
TARGETS = [APP_TARGET, NSE_TARGET, WIDGET_TARGET, CAROUSEL_TARGET].freeze
CONFIGURATIONS = %w[Debug Release Debug-FID Release-FID].freeze

EXAMPLE_DIR = File.expand_path('..', __dir__)
IOS_DIR = File.join(EXAMPLE_DIR, 'ios')
PROJECT_PATH = File.join(IOS_DIR, "#{APP_TARGET}.xcodeproj")
TRACKED_PROJECT_PATH = "#{PROJECT_PATH}.tracked".freeze

def find_target(project, name)
  project.targets.find { |candidate| candidate.name == name } ||
    abort("#{File.basename(project.path)} has no #{name} target; run again with --fresh")
end

# Removes a remote package and every product of it that a target links.
def remove_package(project, url)
  project.root_object.package_references.select { |package| package.respond_to?(:repositoryURL) && package.repositoryURL == url }.each do |package|
    project.targets.each do |target|
      target.package_product_dependencies.select { |dependency| dependency.package == package }.each do |dependency|
        target.frameworks_build_phase.files.select { |file| file.product_ref == dependency }.each(&:remove_from_project)
        dependency.remove_from_project
      end
    end
    package.remove_from_project
  end
end

def add_package(project, url, requirement)
  package = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
  package.repositoryURL = url
  package.requirement = requirement
  project.root_object.package_references << package
  package
end

def link_product(project, target_name, package, product_name)
  target = find_target(project, target_name)
  dependency = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  dependency.package = package
  dependency.product_name = product_name
  target.package_product_dependencies << dependency

  build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
  build_file.product_ref = dependency
  target.frameworks_build_phase.files << build_file
end

def save_tracked
  abort("#{PROJECT_PATH} does not exist") unless File.exist?(PROJECT_PATH)
  FileUtils.rm_rf(TRACKED_PROJECT_PATH)
  FileUtils.cp_r(PROJECT_PATH, TRACKED_PROJECT_PATH)
  FileUtils.rm_rf(File.join(TRACKED_PROJECT_PATH, 'xcuserdata'))
  FileUtils.rm_rf(File.join(TRACKED_PROJECT_PATH, 'project.xcworkspace'))
  project = Xcodeproj::Project.open(TRACKED_PROJECT_PATH)
  PROVIDER_PACKAGE_URLS.each { |url| remove_package(project, url) }
  project.save
  puts "Saved #{File.basename(TRACKED_PROJECT_PATH)}; review the diff before committing."
end

def link_provider_files(provider)
  # Hard links rather than symlinks, so Xcode's file watching sees the provider's files directly.
  FileUtils.ln(
    File.join(IOS_DIR, APP_TARGET, "GoogleService-Info_#{provider}.plist"),
    File.join(IOS_DIR, APP_TARGET, 'GoogleService-Info.plist'),
    force: true
  )
  TARGETS.each do |target|
    build_settings = File.join(IOS_DIR, target, 'BuildSettings')
    CONFIGURATIONS.each do |configuration|
      FileUtils.ln(
        File.join(build_settings, provider, "#{configuration}.xcconfig"),
        File.join(build_settings, ".#{configuration}.xcconfig"),
        force: true
      )
    end
  end
end

# The wrapper's SwiftPM plugin links the push provider android/gradle.properties names.
def set_push_provider(provider)
  file = File.join(EXAMPLE_DIR, 'android', 'gradle.properties')
  text = File.read(file)
  line = "customerio_push_provider=#{provider}"
  updated = text.match?(/^customerio_push_provider=.*$/) ? text.sub(/^customerio_push_provider=.*$/, line) : "#{text.chomp}\n#{line}\n"
  File.write(file, updated) unless updated == text
end

def setup(provider, fresh:)
  package_json = JSON.parse(File.read(File.join(EXAMPLE_DIR, '..', 'package.json')))
  customerio_ios_version = package_json.fetch('cioNativeiOSSdkVersion').sub(/\A=\s*/, '')

  if fresh || !File.exist?(PROJECT_PATH)
    FileUtils.rm_rf(PROJECT_PATH)
    FileUtils.cp_r(TRACKED_PROJECT_PATH, PROJECT_PATH)
  end
  link_provider_files(provider)
  set_push_provider(provider)

  project = Xcodeproj::Project.open(PROJECT_PATH)
  PROVIDER_PACKAGE_URLS.each { |url| remove_package(project, url) }

  # Up to Next Major from the pin's major version, as the README tells customers: the SDK's package pins the
  # exact version, and an exact version here too would conflict as soon as the SDK's pin moves
  # (scripts/test_extension_pin_resolution.sh checks the project this writes).
  customerio_ios = add_package(
    project,
    CUSTOMERIO_IOS_URL,
    { 'kind' => 'upToNextMajorVersion', 'minimumVersion' => "#{customerio_ios_version.split('.').first}.0.0" }
  )
  link_product(project, NSE_TARGET, customerio_ios, provider == 'fcm' ? 'MessagingPushFCM' : 'MessagingPushAPN')
  link_product(project, WIDGET_TARGET, customerio_ios, 'LiveActivities_Attributes')
  link_product(project, WIDGET_TARGET, customerio_ios, 'LiveActivities_Templates')
  link_product(project, CAROUSEL_TARGET, customerio_ios, 'MessagingPushCarousel')

  if provider == 'fcm'
    firebase = add_package(
      project,
      FIREBASE_URL,
      { 'kind' => 'upToNextMajorVersion', 'minimumVersion' => FIREBASE_MINIMUM_VERSION }
    )
    link_product(project, APP_TARGET, firebase, 'FirebaseMessaging')
  end

  project.save
  puts "Prepared #{File.basename(PROJECT_PATH)} for #{provider.upcase} with customerio-ios #{customerio_ios_version}"
end

if ARGV == ['--save-tracked']
  save_tracked
else
  provider = ARGV.first.to_s.downcase
  options = ARGV.drop(1)
  unless PROVIDERS.include?(provider) && (options - ['--fresh']).empty?
    abort("usage: setup_ios_project.rb #{PROVIDERS.join('|')} [--fresh]\n       setup_ios_project.rb --save-tracked")
  end
  setup(provider, fresh: options.include?('--fresh'))
end
