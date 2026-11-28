# frozen_string_literal: true

# Unit tests for ios/cocoapods_swift_packages.rb against real Xcodeproj projects and stubbed CocoaPods targets.
# Usage: ruby scripts/test_cocoapods_swift_packages.rb (needs the xcodeproj gem and Node.js)

require 'fileutils'
require 'json'
require 'minitest/autorun'
require 'securerandom'
require 'tmpdir'
require 'xcodeproj'
begin
  require 'cocoapods'
rescue LoadError, Gem::LoadError
  # The module only needs these two from CocoaPods.
  module Pod
    class Informative < StandardError; end

    module UI
      def self.warnings
        @warnings ||= []
      end

      def self.warn(message)
        warnings << message
      end
    end
  end
end
require_relative '../ios/cocoapods_swift_packages'

class CocoaPodsSwiftPackagesTest < Minitest::Test
  REPO_ROOT = File.expand_path('..', __dir__)
  Spec = Struct.new(:name)
  PodTarget = Struct.new(:pod_name, :label, :specs, :product_module_name, :static_library) do
    def build_as_static_library?
      static_library
    end
  end
  InstallationResult = Struct.new(:native_target)
  InstallationResults = Struct.new(:pod_target_installation_results)
  Installer = Struct.new(:pod_targets, :pods_project, :pod_target_subprojects, :target_installation_results,
                         :aggregate_targets, :generated_pod_targets)
  XCConfig = Struct.new(:attributes, :saved_to) do
    def save_as(path)
      self.saved_to = path
    end
  end
  AggregateTarget = Struct.new(:xcconfigs) do
    def xcconfig_path(name)
      "Pods-App.#{name.downcase}.xcconfig"
    end
  end

  MAIN = {
    version: '5.3.1',
    products: %w[DataPipelines MessagingPushAPN],
    subspecs: { 'location' => %w[Location], 'geofence' => %w[Location LocationGeofence] },
    firebase_subspecs: %w[fcm],
    notes: { 'location' => 'is deprecated.' },
  }.freeze

  def setup
    @dir = Dir.mktmpdir
    registrations.clear
    %i[$customerio_location_enabled $customerio_geofence_enabled $customerio_live_activities_enabled].each do |name|
      eval("#{name} = nil", binding, __FILE__, __LINE__) # rubocop:disable Security/Eval
    end
    Pod::UI.warnings.clear if Pod::UI.respond_to?(:warnings)
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def registrations
    CustomerIO::SwiftPackages.registrations
  end

  def project(name = 'Pods')
    Xcodeproj::Project.new(File.join(@dir, "#{name}.xcodeproj"))
  end

  def library(project, name)
    project.new_target(:static_library, name, :ios, '15.1')
  end

  def framework(project, name)
    project.new_target(:framework, name, :ios, '15.1')
  end

  def installer(pod_targets, pods_project, subprojects: [], results: nil, aggregate: [], generated: nil)
    Installer.new(pod_targets, pods_project, subprojects, results && InstallationResults.new(results), aggregate,
                  generated)
  end

  def pod_target(label, specs = ['customerio-reactnative'], pod_name: 'customerio-reactnative', static: true)
    PodTarget.new(pod_name, label, specs.map { |s| Spec.new(s) }, pod_name.tr('-', '_'), static)
  end

  def packages(target)
    target.package_product_dependencies.group_by { |d| d.package.repositoryURL }
          .transform_values { |deps| deps.map(&:product_name).sort }
  end

  # Switches

  def test_switches_come_from_globals_when_any_is_set
    $customerio_geofence_enabled = true
    $customerio_live_activities_enabled = '0'
    switches = CustomerIO::SwiftPackages.module_switches(REPO_ROOT, '/nonexistent')
    assert_equal({ 'location' => true, 'geofence' => true, 'liveActivities' => false }, switches)
  end

  def test_switches_fall_back_to_gradle_properties
    FileUtils.mkdir_p(File.join(@dir, 'android'))
    File.write(File.join(@dir, 'android', 'gradle.properties'),
               "customerio_location_enabled=y\ncustomerio_live_activities_enabled=TRUE\n")
    switches = CustomerIO::SwiftPackages.module_switches(REPO_ROOT, @dir)
    assert_equal({ 'location' => true, 'geofence' => false, 'liveActivities' => true }, switches)
  end

  def test_switches_are_off_without_globals_or_gradle_properties
    switches = CustomerIO::SwiftPackages.module_switches(REPO_ROOT, @dir)
    assert_equal({ 'location' => false, 'geofence' => false, 'liveActivities' => false }, switches)
  end

  def test_app_root_follows_react_natives_app_path
    ios = File.join(@dir, 'ios')
    ENV.delete('APP_PATH')
    assert_equal @dir, CustomerIO::SwiftPackages.app_root(ios)
    ENV['APP_PATH'] = '../..'
    assert_equal File.dirname(@dir), CustomerIO::SwiftPackages.app_root(ios)
    ENV['APP_PATH'] = '/somewhere/app'
    assert_equal '/somewhere/app', CustomerIO::SwiftPackages.app_root(ios)
  ensure
    ENV.delete('APP_PATH')
  end

  # Wiring

  def test_links_products_and_builds_a_static_library_into_the_shared_products_folder
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = library(pods, 'customerio-reactnative')
    xcconfig = XCConfig.new({ 'OTHER_SWIFT_FLAGS' =>
      '-Xcc -fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customerio-reactnative/customerio_reactnative.modulemap"' })
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods,
                                               aggregate: [AggregateTarget.new({ 'Release' => xcconfig })]))

    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines MessagingPushAPN] }, packages(target))
    package = pods.root_object.package_references.first
    assert_equal({ 'kind' => 'exactVersion', 'version' => '5.3.1' }, package.requirement)
    assert_equal ['${PODS_CONFIGURATION_BUILD_DIR}'],
                 target.build_configurations.map { |c| c.build_settings['CONFIGURATION_BUILD_DIR'] }.uniq
    assert_includes xcconfig.attributes['OTHER_SWIFT_FLAGS'],
                    '"${PODS_CONFIGURATION_BUILD_DIR}/customerio_reactnative.modulemap"'
    assert_equal 'Pods-App.release.xcconfig', xcconfig.saved_to
  end

  def test_a_framework_gets_the_products_folder_on_its_swift_search_path
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = framework(pods, 'customerio-reactnative')
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative', static: false)], pods))
    paths = target.build_configurations.first.build_settings['SWIFT_INCLUDE_PATHS']
    assert_equal ['$(inherited)', CustomerIO::SwiftPackages::SEARCH_PATH], paths
    assert_nil target.build_configurations.first.build_settings['CONFIGURATION_BUILD_DIR']
  end

  def test_subspecs_add_their_products_and_fcm_adds_firebase
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = library(pods, 'customerio-reactnative')
    specs = %w[customerio-reactnative customerio-reactnative/geofence customerio-reactnative/fcm]
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative', specs)], pods))
    assert_equal(
      {
        CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines Location LocationGeofence MessagingPushAPN],
        CustomerIO::SwiftPackages::FIREBASE_URL => %w[FirebaseMessaging],
      },
      packages(target)
    )
  end

  def test_rerunning_without_a_subspec_removes_what_it_added
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = library(pods, 'customerio-reactnative')
    specs = %w[customerio-reactnative customerio-reactnative/location customerio-reactnative/fcm]
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative', specs)], pods))
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods))
    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines MessagingPushAPN] }, packages(target))
    assert_equal [CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL], pods.root_object.package_references.map(&:repositoryURL)
  end

  def test_finds_targets_in_sub_projects_and_scoped_targets
    registrations['customerio-reactnative'] = MAIN
    pods = project
    sub = project('customerio-reactnative')
    static = library(sub, 'customerio-reactnative-library')
    dynamic = framework(sub, 'customerio-reactnative-framework')
    targets = [pod_target('customerio-reactnative-library'),
               pod_target('customerio-reactnative-framework', static: false)]
    CustomerIO::SwiftPackages.apply!(installer(targets, pods, subprojects: [sub]))
    [static, dynamic].each { |t| assert_equal %w[DataPipelines MessagingPushAPN], packages(t).values.flatten }
    assert_empty pods.root_object.package_references
    assert_equal 1, sub.root_object.package_references.size
  end

  def test_each_variant_gets_the_products_of_its_own_subspecs
    registrations['customerio-reactnative'] = MAIN
    pods = project
    plain = library(pods, 'customerio-reactnative-library')
    with_fcm = framework(pods, 'customerio-reactnative-framework')
    targets = [pod_target('customerio-reactnative-library'),
               pod_target('customerio-reactnative-framework',
                          %w[customerio-reactnative customerio-reactnative/location customerio-reactnative/fcm],
                          static: false)]
    CustomerIO::SwiftPackages.apply!(installer(targets, pods))
    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines MessagingPushAPN] }, packages(plain))
    assert_equal(
      {
        CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines Location MessagingPushAPN],
        CustomerIO::SwiftPackages::FIREBASE_URL => %w[FirebaseMessaging],
      },
      packages(with_fcm)
    )
  end

  def test_uses_cocoapods_installation_results_when_present
    registrations['customerio-reactnative'] = MAIN
    pods = project
    elsewhere = library(project('Other'), 'customerio-reactnative')
    results = { 'customerio-reactnative' => InstallationResult.new(elsewhere) }
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods, results: results))
    assert_equal %w[DataPipelines MessagingPushAPN], packages(elsewhere).values.flatten
  end

  def test_a_missing_or_sourceless_target_fails_with_a_message
    registrations['customerio-reactnative'] = MAIN
    error = assert_raises(Pod::Informative) do
      CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], project))
    end
    assert_match(/couldn't find the Xcode target `customerio-reactnative`/, error.message)

    pods = project
    pods.new_aggregate_target('customerio-reactnative')
    assert_raises(Pod::Informative) do
      CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods))
    end
  end

  def test_refuses_customerio_ios_trunk_pods
    registrations['customerio-reactnative'] = MAIN
    pods = project
    library(pods, 'customerio-reactnative')
    targets = [pod_target('customerio-reactnative'),
               pod_target('CustomerIOLiveActivitiesAttributes', pod_name: 'CustomerIOLiveActivitiesAttributes'),
               pod_target('CioFirebaseWrapper', pod_name: 'CioFirebaseWrapper')]
    error = assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.apply!(installer(targets, pods)) }
    assert_match(/CocoaPods pods: CioFirebaseWrapper, CustomerIOLiveActivitiesAttributes\./, error.message)
  end

  def test_new_objects_never_reuse_an_id
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = library(pods, 'customerio-reactnative')
    taken = target.uuid
    ids = [taken, taken, 'AAAAAAAAAAAAAAAAAAAAAAA1', 'AAAAAAAAAAAAAAAAAAAAAAA2', 'AAAAAAAAAAAAAAAAAAAAAAA3']
    pods.define_singleton_method(:generate_uuid) { ids.shift || SecureRandom.hex(12).upcase }
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods))
    assert_equal target, pods.objects_by_uuid[taken]
    assert_equal 2, target.package_product_dependencies.size
  end

  def test_rich_push_subspecs_pick_the_push_product
    registrations['customerio-reactnative-richpush'] = {
      version: '5.3.1', products: [], subspecs: { 'apn' => %w[MessagingPushAPN], 'fcm' => %w[MessagingPushFCM] },
      firebase_subspecs: [], notes: {},
    }
    pods = project
    target = library(pods, 'customerio-reactnative-richpush')
    specs = %w[customerio-reactnative-richpush customerio-reactnative-richpush/fcm]
    targets = [pod_target('customerio-reactnative-richpush', specs, pod_name: 'customerio-reactnative-richpush')]
    CustomerIO::SwiftPackages.apply!(installer(targets, pods))
    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[MessagingPushFCM] }, packages(target))
  end

  class FakeInstaller
    attr_reader :pod_targets, :validated

    def aggregate_targets
      []
    end

    def initialize(pod_targets)
      @pod_targets = pod_targets
    end

    private

    def validate_targets
      @validated = true
    end

    def run_podfile_post_install_hooks; end
  end

  def test_trunk_pods_are_refused_before_cocoapods_validates_targets
    installer = FakeInstaller.new([pod_target('CioFirebaseWrapper', pod_name: 'CioFirebaseWrapper')])
    installer.singleton_class.prepend(CustomerIO::SwiftPackages::InstallerHook)
    error = assert_raises(Pod::Informative) { installer.send(:validate_targets) }
    assert_match(/use `pod 'customerio-reactnative\/fcm'/, error.message)
    assert_nil installer.validated

    clean = FakeInstaller.new([pod_target('customerio-reactnative')])
    clean.singleton_class.prepend(CustomerIO::SwiftPackages::InstallerHook)
    clean.send(:validate_targets)
    assert clean.validated
  end

  def test_applies_once_per_install
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = library(pods, 'customerio-reactnative')
    install = installer([pod_target('customerio-reactnative')], pods)
    CustomerIO::SwiftPackages.apply!(install)
    target.package_product_dependencies.clear
    CustomerIO::SwiftPackages.apply!(install)
    assert_empty target.package_product_dependencies
  end

  def test_a_json_podspec_registers_by_name
    CustomerIO::SwiftPackages.register('customerio-reactnative-richpush', version: '5.3.1', products: [],
                                                                          subspecs: { 'apn' => %w[MessagingPushAPN] })
    assert_equal({ 'apn' => %w[MessagingPushAPN] }, registrations['customerio-reactnative-richpush'][:subspecs])
  end

  def test_a_target_cocoapods_kept_from_the_last_install_is_left_as_is
    registrations['customerio-reactnative'] = MAIN
    pods = project
    kept = library(pods, 'customerio-reactnative')
    xcconfig = XCConfig.new({ 'OTHER_SWIFT_FLAGS' =>
      '-fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customerio-reactnative/customerio_reactnative.modulemap"' })
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods, generated: [],
                                               aggregate: [AggregateTarget.new({ 'Release' => xcconfig })]))
    assert_empty kept.package_product_dependencies
    assert_includes xcconfig.attributes['OTHER_SWIFT_FLAGS'], '"${PODS_CONFIGURATION_BUILD_DIR}/customerio_reactnative.modulemap"'
  end

  def test_two_static_variants_keep_their_own_folders
    registrations['customerio-reactnative'] = MAIN
    pods = project
    location = library(pods, 'customerio-reactnative-location')
    live = library(pods, 'customerio-reactnative-live')
    targets = [pod_target('customerio-reactnative-location', %w[customerio-reactnative customerio-reactnative/location]),
               pod_target('customerio-reactnative-live', %w[customerio-reactnative customerio-reactnative/liveactivities])]
    xcconfig = XCConfig.new({ 'OTHER_SWIFT_FLAGS' =>
      '-fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customerio-reactnative-location/customerio_reactnative.modulemap"' })
    CustomerIO::SwiftPackages.apply!(installer(targets, pods, aggregate: [AggregateTarget.new({ 'Release' => xcconfig })]))
    [location, live].each do |target|
      assert_nil target.build_configurations.first.build_settings['CONFIGURATION_BUILD_DIR']
      assert_includes target.build_configurations.first.build_settings['SWIFT_INCLUDE_PATHS'],
                      CustomerIO::SwiftPackages::SEARCH_PATH
    end
    assert_includes xcconfig.attributes['OTHER_SWIFT_FLAGS'], 'customerio-reactnative-location/customerio_reactnative.modulemap'
    assert_includes packages(location)[CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL], 'Location'
  end

  AppTarget = Struct.new(:product_type)
  AggregateWithUsers = Struct.new(:label, :pod_targets, :user_targets)

  def test_refuses_the_rich_push_pod_in_an_app_without_the_sdk
    rich_push = pod_target('customerio-reactnative-richpush', pod_name: 'customerio-reactnative-richpush')
    app = AggregateWithUsers.new('Pods-App', [rich_push], [AppTarget.new('com.apple.product-type.application')])
    extension = AggregateWithUsers.new('Pods-NotificationService', [rich_push],
                                       [AppTarget.new('com.apple.product-type.app-extension')])
    install = installer([rich_push], project, aggregate: [extension])
    CustomerIO::SwiftPackages.refuse_rich_push_in_app!(install)
    install.aggregate_targets = [app, extension]
    error = assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.refuse_rich_push_in_app!(install) }
    assert_match(/Pods-App installs customerio-reactnative-richpush/, error.message)
  end

  # React Native's SPMManager

  class FakeSPMManager
    attr_reader :applied_with

    def initialize
      @dependencies_by_pod = { 'customerio-reactnative' => [:ours], 'other-pod' => [:theirs] }
    end

    def apply_on_post_install(_installer)
      @applied_with = @dependencies_by_pod.keys
    end
  end

  def test_cocoapods_post_install_applies_when_react_native_did_not
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = library(pods, 'customerio-reactnative')
    install = FakeInstaller.new([pod_target('customerio-reactnative')])
    install.define_singleton_method(:pods_project) { pods }
    install.define_singleton_method(:pod_target_subprojects) { [] }
    install.define_singleton_method(:target_installation_results) { nil }
    install.define_singleton_method(:aggregate_targets) { [] }
    install.singleton_class.prepend(CustomerIO::SwiftPackages::InstallerHook)
    install.send(:run_podfile_post_install_hooks)
    assert_equal 2, target.package_product_dependencies.size
  end

  def test_the_hook_takes_our_pods_out_of_react_natives_list
    registrations['customerio-reactnative'] = MAIN
    manager = FakeSPMManager.new
    manager.singleton_class.prepend(CustomerIO::SwiftPackages::SPMManagerHook)
    pods = project
    library(pods, 'customerio-reactnative')
    manager.apply_on_post_install(installer([pod_target('customerio-reactnative')], pods))
    assert_equal ['other-pod'], manager.applied_with
    assert_equal 1, pods.root_object.package_references.size
  end
end
