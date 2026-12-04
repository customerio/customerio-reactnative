# frozen_string_literal: true

# Unit tests for ios/cocoapods_swift_packages.rb against real Xcodeproj projects and stubbed CocoaPods targets.
# Usage: ruby scripts/test_cocoapods_swift_packages.rb (needs the xcodeproj gem; the podspec test needs CocoaPods)

require 'fileutils'
require 'json'
require 'minitest/autorun'
require 'open3'
require 'rbconfig'
require 'securerandom'
require 'tmpdir'
require 'xcodeproj'
# The module only needs this from CocoaPods. (CocoaPods itself can't load next to minitest here: its activesupport
# wants an older minitest. The podspec test runs CocoaPods in a child process.)
module Pod
  class Informative < StandardError; end

  module UI
    def self.message(_text); end

    def self.warn(text)
      warnings << text
    end

    def self.warnings
      @warnings ||= []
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

    # With generate_multiple_pod_projects, each pod gets a project named after it.
    def project_name
      pod_name
    end
  end
  Sandbox = Struct.new(:root) do
    def pod_target_project_path(name)
      Pathname.new(root) + "#{name}.xcodeproj"
    end

    def target_support_files_root
      Pathname.new(root) + 'Target Support Files'
    end
  end
  Options = Struct.new(:incremental_installation, :skip_pods_project_generation) do
    def skip_pods_project_generation?
      skip_pods_project_generation
    end
  end
  Podfile = Struct.new(:installation_options)
  InstallationResult = Struct.new(:native_target)
  InstallationResults = Struct.new(:pod_target_installation_results)
  Installer = Struct.new(:pod_targets, :pods_project, :pod_target_subprojects, :target_installation_results,
                         :aggregate_targets, :generated_pod_targets, :sandbox, :podfile, :clean_install)
  XCConfig = Struct.new(:attributes, :saved_to) do
    def save_as(path)
      self.saved_to = path
    end
  end
  AggregateTarget = Struct.new(:xcconfigs) do
    def xcconfig_path(name)
      "Pods-App.#{name.downcase}.xcconfig"
    end

    def pod_targets
      []
    end
  end

  MAIN = {
    version: '5.3.1',
    products: %w[DataPipelines],
    subspecs: CustomerIO::SwiftPackages::PUSH_PRODUCTS.merge('location' => %w[Location],
                                                             'geofence' => %w[Location LocationGeofence]),
    push_provider: nil,
    no_push_products: %w[MessagingPush],
  }.freeze

  def setup
    @dir = Dir.mktmpdir
    # React Native's use_react_native! exports it; a value from the shell mustn't reach these tests.
    @react_native_path = ENV.delete('REACT_NATIVE_PATH')
    registrations.clear
    Pod::UI.warnings.clear
    %i[$customerio_location_enabled $customerio_geofence_enabled $customerio_live_activities_enabled
       $customerio_push_provider].each do |name|
      eval("#{name} = nil", binding, __FILE__, __LINE__) # rubocop:disable Security/Eval
    end
  end

  def teardown
    FileUtils.rm_rf(@dir)
    ENV['REACT_NATIVE_PATH'] = @react_native_path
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

  def installer(pod_targets, pods_project, subprojects: [], results: nil, aggregate: [], generated: nil,
                incremental: false, skip_generation: false, sandbox_root: @dir)
    Installer.new(pod_targets, pods_project, subprojects, results && InstallationResults.new(results), aggregate,
                  generated, Sandbox.new(sandbox_root), Podfile.new(Options.new(incremental, skip_generation)))
  end

  # Writes `Target Support Files/<name>/<name>.release.xcconfig` in the sandbox and returns its path.
  def support_xcconfig(name, content, sandbox_root: @dir)
    path = File.join(sandbox_root, 'Target Support Files', name, "#{name}.release.xcconfig")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  # The project the last install generated, at Pods/<name>.xcodeproj: one static target per label, built into the
  # shared folder (flattened) or into its own.
  def last_generated_project(name, flattened_by_label)
    pods = project(name)
    flattened_by_label.each do |label, flattened|
      target = library(pods, label)
      next unless flattened

      target.build_configurations.each { |c| c.build_settings['CONFIGURATION_BUILD_DIR'] = '${PODS_CONFIGURATION_BUILD_DIR}' }
    end
    pods.save
  end

  def pod_target(label, specs = ['customerio-reactnative'], pod_name: 'customerio-reactnative', static: true)
    PodTarget.new(pod_name, label, specs.map { |s| Spec.new(s) }, pod_name.tr('-', '_'), static)
  end

  # An app target in the app's own project, linking these Swift package products.
  def app_target(*products)
    target = project('App').new_target(:application, 'App', :ios, '15.1')
    products.each do |product|
      dependency = target.project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
      dependency.product_name = product
      target.package_product_dependencies << dependency
    end
    target
  end

  def packages(target)
    target.package_product_dependencies.group_by { |d| d.package.repositoryURL }
          .transform_values { |deps| deps.map(&:product_name).sort }
  end

  # Switches

  def test_switches_come_from_podfile_globals
    $customerio_geofence_enabled = true
    $customerio_live_activities_enabled = '0'
    switches = CustomerIO::SwiftPackages.module_switches
    assert_equal({ 'location' => true, 'geofence' => true, 'liveActivities' => false, 'pushProvider' => nil }, switches)
  end

  def test_the_push_provider_global_is_a_switch
    $customerio_push_provider = 'FCM-core'
    switches = CustomerIO::SwiftPackages.module_switches
    assert_equal({ 'location' => false, 'geofence' => false, 'liveActivities' => false, 'pushProvider' => 'fcm-core' },
                 switches)
    $customerio_push_provider = 'apns'
    error = assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.module_switches }
    assert_match(/isn't a push provider/, error.message)
  end

  def test_switches_are_off_without_globals
    switches = CustomerIO::SwiftPackages.module_switches
    assert_equal({ 'location' => false, 'geofence' => false, 'liveActivities' => false, 'pushProvider' => nil }, switches)
  end

  # 7.x apps set android/gradle.properties' location and geofence keys for Android alone, and iOS took its modules
  # from subspecs only. An unchanged 7.x APN Podfile must still get neither module on iOS.
  def test_a_7x_app_with_android_location_gets_no_ios_location
    FileUtils.mkdir_p(File.join(@dir, 'android'))
    FileUtils.mkdir_p(File.join(@dir, 'ios'))
    File.write(File.join(@dir, 'android', 'gradle.properties'),
               "customerio_location_enabled=true\ncustomerio_geofence_enabled=true\n")
    evaluated = evaluate_podspec(app_root: @dir)
    refute_match(/CIO_LOCATION_ENABLED|CIO_GEOFENCE_ENABLED/, evaluated['flags'])

    registrations['customerio-reactnative'] = evaluated['registration'].transform_keys(&:to_sym)
    pods = project
    target = library(pods, 'customerio-reactnative')
    apn = pod_target('customerio-reactnative', %w[customerio-reactnative customerio-reactnative/apn])
    CustomerIO::SwiftPackages.apply!(installer([apn], pods))
    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines MessagingInApp MessagingInbox
                                                                       MessagingPushAPN] },
                 packages(target))
  end

  # Evaluates the real podspec with CocoaPods in a child process, the way `pod install` in <app_root>/ios would
  # (React Native exports APP_PATH for podspecs), and returns its Swift flags and registration.
  def evaluate_podspec(app_root:)
    script = <<~RUBY
      require 'cocoapods'
      def min_ios_version_supported; '15.1'; end
      def install_modules_dependencies(_spec); end
      spec = Pod::Specification.from_file(ARGV[0])
      puts JSON.generate(flags: spec.attributes_hash['pod_target_xcconfig']['OTHER_SWIFT_FLAGS'],
                         registration: CustomerIO::SwiftPackages.registrations['customerio-reactnative'])
    RUBY
    output, status = Open3.capture2e({ 'APP_PATH' => app_root }, RbConfig.ruby, '-e', script,
                                     File.join(REPO_ROOT, 'customerio-reactnative.podspec'),
                                     chdir: File.join(app_root, 'ios'))
    skip "evaluating the podspec needs CocoaPods: #{output.lines.first}" if output.include?('cannot load such file -- cocoapods')
    assert status.success?, output
    JSON.parse(output.lines.last)
  end

  # React Native version

  # Writes <app>/node_modules/react-native/package.json with this version and returns that folder.
  def react_native(version)
    folder = File.join(@dir, 'node_modules', 'react-native')
    FileUtils.mkdir_p(folder)
    File.write(File.join(folder, 'package.json'), JSON.generate(name: 'react-native', version: version))
    folder
  end

  def sdk_install
    installer([pod_target('customerio-reactnative')], nil)
  end

  # Older React Native exports the path as the Podfile gave it, relative to the Podfile's folder.
  def test_refuses_react_native_before_0_79
    react_native('0.78.3')
    error = assert_raises(Pod::Informative) do
      CustomerIO::SwiftPackages.refuse_unsupported_react_native!(sdk_install, '../node_modules/react-native',
                                                                 File.join(@dir, 'ios'))
    end
    assert_match(/needs React Native 0\.79 or later on iOS, and this app has React Native 0\.78\.3\./, error.message)
  end

  # Release candidates and nightlies of 0.79 and later pass, as npm's peer ranges wouldn't let them.
  def test_accepts_react_native_0_79_and_later_including_prereleases
    %w[0.79.0-rc.3 0.79.7 0.88.0 0.90.0-nightly-20261120-0123abcdef 1000.0.0].each do |version|
      CustomerIO::SwiftPackages.refuse_unsupported_react_native!(sdk_install, react_native(version))
    end
  end

  # A Notification Service Extension's rich push pod doesn't need React Native, and a Podfile that doesn't call
  # use_react_native! exports no path.
  def test_an_install_without_the_sdk_pod_or_react_native_isnt_checked
    folder = react_native('0.78.3')
    extension = installer([pod_target('customerio-reactnative-richpush', pod_name: 'customerio-reactnative-richpush')], nil)
    CustomerIO::SwiftPackages.refuse_unsupported_react_native!(extension, folder)
    CustomerIO::SwiftPackages.refuse_unsupported_react_native!(sdk_install, nil)
  end

  # React Native's autolinking evaluates the podspec before use_react_native! exports the path, so the install hook
  # checks, before CocoaPods' own target checks.
  def test_the_installer_hook_refuses_react_native_before_0_79
    ENV['REACT_NATIVE_PATH'] = react_native('0.77.3')
    install = FakeInstaller.new([pod_target('customerio-reactnative')])
    install.singleton_class.prepend(CustomerIO::SwiftPackages::InstallerHook)
    error = assert_raises(Pod::Informative) { install.send(:validate_targets) }
    assert_match(/this app has React Native 0\.77\.3/, error.message)
    assert_nil install.validated
  end

  # The two podspecs can load the module through different paths (pnpm: the real path and node_modules' symlink), which
  # Ruby 2.6 loads twice. The second load must keep the first pod's registration.
  def test_loading_through_a_second_path_keeps_registrations
    real = File.join(@dir, 'store', 'ios')
    FileUtils.mkdir_p(real)
    FileUtils.cp(File.join(REPO_ROOT, 'ios', 'cocoapods_swift_packages.rb'), real)
    FileUtils.mkdir_p(File.join(@dir, 'node_modules'))
    File.symlink(File.join(@dir, 'store'), File.join(@dir, 'node_modules', 'customerio-reactnative'))
    linked = File.join(@dir, 'node_modules', 'customerio-reactnative', 'ios')
    script = <<~RUBY
      module Pod; class Informative < StandardError; end; end
      load File.join(ARGV[0], 'cocoapods_swift_packages.rb')
      CustomerIO::SwiftPackages.register('customerio-reactnative', version: '5.3.2', products: [])
      load File.join(ARGV[1], 'cocoapods_swift_packages.rb')
      CustomerIO::SwiftPackages.register('customerio-reactnative-richpush', version: '5.3.2', products: [])
      puts CustomerIO::SwiftPackages.registrations.keys.join(',')
    RUBY
    output, status = Open3.capture2e(RbConfig.ruby, '-W', '-e', script, real, linked)
    assert status.success?, output
    assert_equal 'customerio-reactnative,customerio-reactnative-richpush', output.lines.last.strip
    refute_match(/already initialized constant/, output)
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

    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines MessagingPush] }, packages(target))
    package = pods.root_object.package_references.first
    assert_equal({ 'kind' => 'exactVersion', 'version' => '5.3.1' }, package.requirement)
    assert_equal ['${PODS_CONFIGURATION_BUILD_DIR}'],
                 target.build_configurations.map { |c| c.build_settings['CONFIGURATION_BUILD_DIR'] }.uniq
    assert_includes xcconfig.attributes['OTHER_SWIFT_FLAGS'],
                    '"${PODS_CONFIGURATION_BUILD_DIR}/customerio_reactnative.modulemap"'
    assert_equal 'Pods-App.release.xcconfig', xcconfig.saved_to
  end

  # A static pod with `s.dependency 'customerio-reactnative'` gets the module map flag in its own xcconfig, which clang
  # rejects when the file isn't there.
  def test_a_pod_that_depends_on_the_sdk_follows_its_module_map_into_the_shared_folder
    registrations['customerio-reactnative'] = MAIN
    pods = project
    library(pods, 'customerio-reactnative')
    dependent = support_xcconfig('MyNativeModule', dependent_xcconfig(OLD_MODULE_MAP_FLAG))
    unrelated = support_xcconfig('React-Core', "OTHER_CFLAGS = $(inherited)\n")
    unrelated_mtime = File.mtime(unrelated)
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods))
    assert_equal dependent_xcconfig(NEW_MODULE_MAP_FLAG), File.read(dependent)
    assert_equal unrelated_mtime, File.mtime(unrelated)
  end

  # Glob characters in the project's path are part of the path, not a pattern.
  def test_a_dependent_pod_is_found_when_the_project_path_has_brackets
    registrations['customerio-reactnative'] = MAIN
    pods = project
    library(pods, 'customerio-reactnative')
    root = File.join(@dir, 'My App [Copy]', 'ios', 'Pods')
    dependent = support_xcconfig('MyNativeModule', dependent_xcconfig(OLD_MODULE_MAP_FLAG), sandbox_root: root)
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods, sandbox_root: root))
    assert_equal dependent_xcconfig(NEW_MODULE_MAP_FLAG), File.read(dependent)
  end

  OLD_MODULE_MAP_FLAG =
    '-fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customerio-reactnative/customerio_reactnative.modulemap"'
  NEW_MODULE_MAP_FLAG = '-fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customerio_reactnative.modulemap"'

  def dependent_xcconfig(flag)
    "OTHER_CFLAGS = $(inherited) #{flag}\nOTHER_SWIFT_FLAGS = $(inherited) -Xcc #{flag}\n"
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

  def test_subspecs_add_their_products
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = library(pods, 'customerio-reactnative')
    specs = %w[customerio-reactnative customerio-reactnative/geofence customerio-reactnative/fcm]
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative', specs)], pods))
    assert_equal(
      { CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL =>
          %w[CioFirebaseWrapper DataPipelines Location LocationGeofence MessagingPushFCM] },
      packages(target)
    )
  end

  def test_no_push_provider_links_messaging_push_only
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = library(pods, 'customerio-reactnative')
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative', %w[customerio-reactnative
                                                                                         customerio-reactnative/nopush])], pods))
    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines MessagingPush] }, packages(target))
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative', %w[customerio-reactnative
                                                                                         customerio-reactnative/apn])], pods))
    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines MessagingPushAPN] }, packages(target))
  end

  def test_a_push_provider_global_replaces_messaging_push
    registrations['customerio-reactnative'] = MAIN.merge(products: %w[DataPipelines MessagingPushFCM CioFirebaseWrapper],
                                                         push_provider: 'fcm')
    pods = project
    target = library(pods, 'customerio-reactnative')
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods))
    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[CioFirebaseWrapper DataPipelines MessagingPushFCM] },
                 packages(target))
  end

  def test_refuses_apn_with_fcm
    registrations['customerio-reactnative'] = MAIN.merge(push_provider: 'fcm-core')
    clean = installer([pod_target('customerio-reactnative', %w[customerio-reactnative customerio-reactnative/fcm])], project)
    CustomerIO::SwiftPackages.refuse_conflicting_push!(clean)
    mixed = installer([pod_target('customerio-reactnative', %w[customerio-reactnative customerio-reactnative/apn])], project)
    error = assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.refuse_conflicting_push!(mixed) }
    assert_match(/both APN and FCM push \(apn, fcm-core/, error.message)
  end

  def test_rerunning_without_a_subspec_removes_what_it_added
    registrations['customerio-reactnative'] = MAIN
    pods = project
    target = library(pods, 'customerio-reactnative')
    specs = %w[customerio-reactnative customerio-reactnative/location customerio-reactnative/fcm]
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative', specs)], pods))
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], pods))
    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines MessagingPush] }, packages(target))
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
    [static, dynamic].each { |t| assert_equal %w[DataPipelines MessagingPush], packages(t).values.flatten }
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
    assert_equal({ CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[DataPipelines MessagingPush] }, packages(plain))
    assert_equal(
      {
        CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL => %w[CioFirebaseWrapper DataPipelines Location MessagingPushFCM],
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
    assert_equal %w[DataPipelines MessagingPush], packages(elsewhere).values.flatten
  end

  # A download-only Podfile (`install! 'cocoapods', :skip_pods_project_generation => true`) has no targets to change;
  # whatever generates the projects adds customerio-ios.
  def test_skip_pods_project_generation_leaves_the_install_alone
    registrations['customerio-reactnative'] = MAIN
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], nil, skip_generation: true))
    assert_empty Dir.glob(File.join(@dir, '**', '*'))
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

    # An app that installed a module's or push provider's pod directly keeps it only through the SDK's switch for it.
    refuse = lambda do |*names|
      listed = names.map { |name| pod_target(name, pod_name: name) }
      assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.refuse_trunk_pods!(installer(listed, pods)) }.message
    end
    message = refuse.call('CustomerIOLocation', 'CustomerIOLiveActivities', 'CustomerIOMessagingPushAPN')
    assert_match(/^  - location: the `location` subspec or `\$customerio_location_enabled = true`$/, message)
    assert_match(/^  - live activities: the `liveactivities` subspec or `\$customerio_live_activities_enabled = true`$/, message)
    assert_match(/^  - APN push: the `apn` subspec or `\$customerio_push_provider = 'apn'`$/, message)
    refute_match(/geofence|FCM push/, message)
    # The widget's pods only need the widget's Swift package.
    refute_match(/turn on what these pods brought/, refuse.call('CustomerIOLiveActivitiesTemplates'))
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
      push_provider: nil, no_push_products: [],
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

    def podfile
      Podfile.new(Options.new(false, false))
    end

    def sandbox
      Sandbox.new('/nonexistent/Pods')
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
    assert_match(/  - FCM push: the `fcm` subspec/, error.message)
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

  # incremental_installation keeps a target whose inputs didn't change; whether it's flattened depends on the other
  # variants, so a change there must regenerate everything.

  def test_two_static_variants_becoming_one_regenerate_every_target
    registrations['customerio-reactnative'] = MAIN
    last_generated_project('customerio-reactnative', 'customerio-reactnative' => false,
                                                     'customerio-reactnative-location' => false)
    install = installer([pod_target('customerio-reactnative')], nil, incremental: true)
    CustomerIO::SwiftPackages.regenerate_if_flattening_changed!(install)
    assert install.clean_install
  end

  def test_one_static_variant_becoming_two_regenerate_every_target
    registrations['customerio-reactnative'] = MAIN
    last_generated_project('customerio-reactnative', 'customerio-reactnative' => true)
    targets = [pod_target('customerio-reactnative'),
               pod_target('customerio-reactnative-location', %w[customerio-reactnative customerio-reactnative/location])]
    install = installer(targets, nil, incremental: true)
    CustomerIO::SwiftPackages.regenerate_if_flattening_changed!(install)
    assert install.clean_install
  end

  def test_unchanged_flattening_or_a_full_install_keeps_cocoapods_incremental
    registrations['customerio-reactnative'] = MAIN
    last_generated_project('customerio-reactnative', 'customerio-reactnative' => true)
    same = installer([pod_target('customerio-reactnative')], nil, incremental: true)
    CustomerIO::SwiftPackages.regenerate_if_flattening_changed!(same)
    refute same.clean_install

    two = [pod_target('customerio-reactnative'),
           pod_target('customerio-reactnative-location', %w[customerio-reactnative customerio-reactnative/location])]
    full = installer(two, nil, incremental: false)
    CustomerIO::SwiftPackages.regenerate_if_flattening_changed!(full)
    refute full.clean_install

    first = installer([pod_target('customerio-reactnative')], nil, incremental: true)
    FileUtils.rm_rf(File.join(@dir, 'customerio-reactnative.xcodeproj'))
    CustomerIO::SwiftPackages.regenerate_if_flattening_changed!(first)
    refute first.clean_install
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

  def test_refuses_the_rich_push_pod_in_an_app_target
    rich_push = pod_target('customerio-reactnative-richpush', pod_name: 'customerio-reactnative-richpush')
    app = AggregateWithUsers.new('Pods-App', [rich_push], [AppTarget.new('com.apple.product-type.application')])
    extension = AggregateWithUsers.new('Pods-NotificationService', [rich_push],
                                       [AppTarget.new('com.apple.product-type.app-extension')])
    install = installer([rich_push], project, aggregate: [extension])
    CustomerIO::SwiftPackages.refuse_rich_push_in_app!(install)
    install.aggregate_targets = [app, extension]
    error = assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.refuse_rich_push_in_app!(install) }
    assert_match(/Pods-App installs customerio-reactnative-richpush/, error.message)
    assert_match(%r{podspecPath: '/.*/customerio-reactnative\.podspec'}, error.message)
    assert_match(/Expo apps must/, error.message)
    # Also next to the SDK's own pod, as when the Podfile names a subspec and autolinking adds the rich push pod.
    sdk = pod_target('customerio-reactnative')
    install.aggregate_targets = [AggregateWithUsers.new('Pods-App', [sdk, rich_push], app.user_targets), extension]
    assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.refuse_rich_push_in_app!(install) }
  end

  # FirebaseMessaging from a pod and from Firebase's Swift package

  def test_warns_when_the_fcm_subspec_brings_the_firebase_pod_next_to_firebases_package
    registrations['customerio-reactnative'] = MAIN
    pods = project
    framework(pods, 'customerio-reactnative')
    sdk = pod_target('customerio-reactnative', %w[customerio-reactnative customerio-reactnative/fcm], static: false)
    firebase = pod_target('FirebaseMessaging', pod_name: 'FirebaseMessaging')
    app = AggregateWithUsers.new('Pods-App', [sdk, firebase], [app_target('FirebaseMessaging')])
    CustomerIO::SwiftPackages.apply!(installer([sdk, firebase], pods, aggregate: [app]))
    warnings = Pod::UI.warnings.grep(/gets FirebaseMessaging/)
    assert_equal 1, warnings.size
    assert_match(/\AApp gets FirebaseMessaging both as a pod and from Firebase's Swift package/, warnings.first)
    assert_match(/`fcm` subspec .* Use `fcm-core`/m, warnings.first)
    # An app with its own `pod 'FirebaseMessaging'` line next to `fcm` keeps the pod after switching.
    assert_match(/remove any `pod 'FirebaseMessaging'` line of your own/, warnings.first)

    # The push provider global brings the pod the same way.
    Pod::UI.warnings.clear
    registrations['customerio-reactnative'] = MAIN.merge(push_provider: 'fcm')
    sdk.specs = [Spec.new('customerio-reactnative')]
    CustomerIO::SwiftPackages.warn_about_two_firebase_messaging_sources(installer([sdk, firebase], pods, aggregate: [app]))
    assert_equal 1, Pod::UI.warnings.size
    assert_match(/`fcm` subspec .* Use `fcm-core`/m, Pod::UI.warnings.first)
  end

  # With `fcm-core`, the pod comes from the app's own Podfile line or another library, not from this SDK.
  def test_a_firebase_pod_from_elsewhere_next_to_firebases_package_warns_without_blaming_fcm
    sdk = pod_target('customerio-reactnative', %w[customerio-reactnative customerio-reactnative/fcm-core])
    firebase = pod_target('FirebaseMessaging', pod_name: 'FirebaseMessaging')
    app = AggregateWithUsers.new('Pods-App', [sdk, firebase], [app_target('FirebaseMessaging')])
    CustomerIO::SwiftPackages.warn_about_two_firebase_messaging_sources(installer([sdk, firebase], nil, aggregate: [app]))
    assert_equal 1, Pod::UI.warnings.size
    refute_match(/`fcm` subspec/, Pod::UI.warnings.first)
    assert_match(/Remove one of them/, Pod::UI.warnings.first)
    # React Native Firebase 27 refuses `$RNFirebaseDisableSPM = true`, so only 26 brings Firebase as pods.
    assert_match(/React Native Firebase 26 with `\$RNFirebaseDisableSPM = true`/, Pod::UI.warnings.first)
  end

  # The package in one app target and `fcm`'s pod in another give neither app two copies.
  def test_each_app_target_is_checked_on_its_own
    with_package = AggregateWithUsers.new('Pods-App', [pod_target('customerio-reactnative', %w[customerio-reactnative/fcm-core])],
                                          [app_target('FirebaseMessaging')])
    fcm = pod_target('customerio-reactnative-fcm', %w[customerio-reactnative/fcm])
    firebase = pod_target('FirebaseMessaging', pod_name: 'FirebaseMessaging')
    with_pod = AggregateWithUsers.new('Pods-AppTwo', [fcm, firebase], [app_target])
    CustomerIO::SwiftPackages.warn_about_two_firebase_messaging_sources(installer([], nil, aggregate: [with_package, with_pod]))
    assert_empty Pod::UI.warnings
  end

  # React Native Firebase 27 links FirebaseMessaging from Firebase's package on its own pod target.
  def test_firebases_package_on_a_pod_target_counts
    pods = project
    rnfb = framework(pods, 'RNFBMessaging')
    dependency = pods.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
    dependency.product_name = 'FirebaseMessaging'
    rnfb.package_product_dependencies << dependency
    targets = [pod_target('customerio-reactnative', %w[customerio-reactnative/fcm]),
               pod_target('FirebaseMessaging', pod_name: 'FirebaseMessaging'),
               pod_target('RNFBMessaging', pod_name: 'RNFBMessaging')]
    app = AggregateWithUsers.new('Pods-App', targets, [app_target('FirebaseCore')])
    CustomerIO::SwiftPackages.warn_about_two_firebase_messaging_sources(installer(targets, pods, aggregate: [app]))
    assert_equal 1, Pod::UI.warnings.size
  end

  # `fcm` keeps working on Firebase's last FirebaseMessaging pod

  def test_fcm_prints_one_note_per_install
    registrations['customerio-reactnative'] = MAIN
    # Two app targets, each with its own variant of the pod on `fcm`.
    targets = [pod_target('customerio-reactnative', %w[customerio-reactnative/fcm]),
               pod_target('customerio-reactnative-location', %w[customerio-reactnative/fcm customerio-reactnative/location])]
    install = installer(targets, nil, skip_generation: true)
    CustomerIO::SwiftPackages.apply!(install)
    CustomerIO::SwiftPackages.apply!(install)
    assert_equal 1, Pod::UI.warnings.size
    note = Pod::UI.warnings.first
    assert_match(/`fcm` keeps working with the FirebaseMessaging pod, whose last release is 12\.19\.0/, note)
    assert_match(/Firebase 13, use `fcm-core` with FirebaseMessaging from Firebase's Swift package/, note)
    assert_includes note, CustomerIO::SwiftPackages::FIREBASE_GUIDE

    # The push provider global brings the same pod.
    Pod::UI.warnings.clear
    registrations['customerio-reactnative'] = MAIN.merge(push_provider: 'fcm')
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative')], nil, skip_generation: true))
    assert_equal [note], Pod::UI.warnings
  end

  def test_no_fcm_note_for_other_providers
    registrations['customerio-reactnative'] = MAIN.merge(push_provider: 'fcm-core')
    # The rich push pod's `fcm` subspec links no Firebase.
    rich_push = pod_target('customerio-reactnative-richpush', %w[customerio-reactnative-richpush/fcm],
                           pod_name: 'customerio-reactnative-richpush')
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative'), rich_push], nil, skip_generation: true))
    registrations['customerio-reactnative'] = MAIN
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customerio-reactnative', %w[customerio-reactnative/apn])], nil,
                                               skip_generation: true))
    assert_empty Pod::UI.warnings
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

  # Registers a pod in a child process whose CocoaPods installer has only the given private steps, with or without
  # React Native's SPMManager, and returns the hooked classes or the install's error.
  def register_with(installer_steps:, spm_manager:)
    script = <<~RUBY
      module Pod
        VERSION = '1.99.0'
        class Informative < StandardError; end
        class Installer
          private

          #{installer_steps.map { |step| "def #{step}; end" }.join("\n")}
        end
      end
      #{'class SPMManager; end' if spm_manager}
      load ARGV[0]
      begin
        CustomerIO::SwiftPackages.register('customerio-reactnative-richpush', version: '5.4.0', products: [])
        hooked = [Pod::Installer, (SPMManager if defined?(SPMManager))].compact.select do |klass|
          klass.ancestors.any? { |mod| mod.name.to_s.start_with?('CustomerIO::') }
        end
        puts "hooked: \#{hooked.join(',')}"
      rescue Pod::Informative => e
        puts e.message
      end
    RUBY
    output, status = Open3.capture2e(RbConfig.ruby, '-e', script, File.join(REPO_ROOT, 'ios', 'cocoapods_swift_packages.rb'))
    assert status.success?, output
    output.strip
  end

  def test_cocoapods_with_its_installer_steps_gets_the_hook
    assert_equal 'hooked: Pod::Installer',
                 register_with(installer_steps: %i[validate_targets run_podfile_post_install_hooks], spm_manager: false)
  end

  def test_without_the_installer_steps_react_natives_spm_manager_keeps_the_install_going
    assert_equal 'hooked: SPMManager', register_with(installer_steps: [], spm_manager: true)
  end

  # Neither hook would add customerio-ios, so the app would only fail to build later.
  def test_pod_install_stops_when_neither_hook_can_run
    steps = { validate_targets: :run_podfile_post_install_hooks, run_podfile_post_install_hooks: :validate_targets }
    steps.each do |present, missing|
      output = register_with(installer_steps: [present], spm_manager: false)
      assert_match(/with CocoaPods 1\.99\.0: its installer has no `#{missing}` step/, output)
      assert_match(/Use CocoaPods 1\.13 to 1\.17/, output)
    end
  end

  # Without CocoaPods' installer steps, React Native's post_install is the only hook, and it checks too.
  def test_react_natives_hook_refuses_react_native_before_0_79
    ENV['REACT_NATIVE_PATH'] = react_native('0.78.3')
    manager = FakeSPMManager.new
    manager.singleton_class.prepend(CustomerIO::SwiftPackages::SPMManagerHook)
    error = assert_raises(Pod::Informative) do
      manager.apply_on_post_install(installer([pod_target('customerio-reactnative')], project))
    end
    assert_match(/this app has React Native 0\.78\.3/, error.message)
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
