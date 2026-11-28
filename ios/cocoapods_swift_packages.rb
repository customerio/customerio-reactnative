# frozen_string_literal: true

require 'json'

module CustomerIO
  # Adds customerio-ios to this package's pods as a Swift package, for apps that build their pods with CocoaPods.
  # No Customer.io pod is installed. React Native's Swift Package Manager mode doesn't use this file
  # (spm/autolinking-plugin.js generates the package there).
  #
  # Each podspec registers its pod here. The main pod also goes through React Native's public `spm_dependency`, so
  # tools that watch it still see it
  # (Expo's precompiled modules keep it a dynamic framework under `useFrameworks: dynamic`). This module then takes
  # the pods out of React Native's SPMManager and wires the packages in itself at post_install, because React Native's
  # own code:
  # - looks for one target named after the pod in the main Pods project, and crashes when CocoaPods put it in a
  #   `generate_multiple_pod_projects` sub-project or scoped it for two app targets with different linkage;
  # - before 0.87 can give a new package object an ID already in use, which leaves Xcode unable to open Pods.xcodeproj;
  # - in 0.87-0.88 builds the app targets' module map path from the pod name, while this pod's module is
  #   `customerio_reactnative`.
  # The behavior otherwise follows React Native 0.89: a static-library pod builds into the shared products folder
  # and the app targets' module map flags follow it; other pods get the shared products folder on their Swift search
  # path.
  module SwiftPackages
    CUSTOMERIO_IOS_URL = 'https://github.com/customerio/customerio-ios.git'
    FIREBASE_URL = 'https://github.com/firebase/firebase-ios-sdk'
    # The range 7.x's `fcm` subspec allowed through CioFirebaseWrapper (>= 8.7.0, < 14.0.0).
    FIREBASE_REQUIREMENT = { 'kind' => 'versionRange', 'minimumVersion' => '8.7.0', 'maximumVersion' => '14.0.0' }.freeze
    MANAGED_URLS = [CUSTOMERIO_IOS_URL, FIREBASE_URL].freeze
    SEARCH_PATH = '${SYMROOT}/${CONFIGURATION}${EFFECTIVE_PLATFORM_NAME}/'
    STATIC_LIBRARY = 'com.apple.product-type.library.static'
    SWITCHES = {
      'location' => '$customerio_location_enabled',
      'geofence' => '$customerio_geofence_enabled',
      'liveActivities' => '$customerio_live_activities_enabled',
    }.freeze
    # Pods customerio-ios published to CocoaPods trunk up to 5.3.1.
    TRUNK_POD = /\A(CustomerIO[A-Za-z]*|CioFirebaseWrapper)\z/

    @registrations = {}
    @announced = {}

    class << self
      attr_reader :registrations

      # The app root for android/gradle.properties: React Native's `use_react_native!(:app_path)`, which it exports as
      # APP_PATH for podspecs (relative to the Podfile's folder or absolute); else the Podfile's parent folder.
      def app_root(installation_root)
        File.expand_path(ENV['APP_PATH'] || '..', installation_root)
      end

      # The optional module switches. Podfile globals win when any is set (the Expo plugin writes them);
      # otherwise the app's android/gradle.properties, read by the SwiftPM plugin's own code. Geofence implies location.
      def module_switches(package_root, app_root)
        globals = SWITCHES.transform_values { |name| global(name) }
        switches =
          if globals.values.any? { |value| !value.nil? }
            globals.transform_values { |value| %w[true y 1].include?(value.to_s.strip.downcase) }
          else
            read_gradle_switches(package_root, app_root)
          end
        switches['location'] ||= switches['geofence']
        switches
      end

      # Called from a podspec, with its spec or (for a pod whose podspec is JSON) its name.
      # - products: customerio-ios products the pod always links
      # - subspecs: subspec name => customerio-ios products it adds
      # - firebase_subspecs: subspecs that add firebase-ios-sdk's FirebaseMessaging
      # - notes: subspec name => the line printed when an app uses it
      def register(spec_or_name, version:, products:, subspecs: {}, firebase_subspecs: [], notes: {})
        name = spec_or_name.is_a?(String) ? spec_or_name : spec_or_name.name
        @registrations[name] = {
          version: version, products: products, subspecs: subspecs, firebase_subspecs: firebase_subspecs, notes: notes,
        }
        install_hook
        return if spec_or_name.is_a?(String) || !respond_to?(:spm_dependency, true)

        spm_dependency(spec_or_name, url: CUSTOMERIO_IOS_URL,
                                     requirement: { kind: 'exactVersion', version: version }, products: products)
      end

      # Two hooks, each of which works without the other: React Native's SPMManager (takes this package's pods out of
      # React Native's list, then wires them in), and CocoaPods' installer (refuses trunk pods before CocoaPods'
      # own target checks, and wires the pods in after the Podfile's post_install if React Native didn't).
      def install_hook
        if defined?(::Pod::Installer) && !::Pod::Installer.ancestors.include?(InstallerHook) &&
           ::Pod::Installer.private_method_defined?(:validate_targets) &&
           ::Pod::Installer.private_method_defined?(:run_podfile_post_install_hooks)
          ::Pod::Installer.prepend(InstallerHook)
        end
        return unless defined?(::SPMManager)
        return if ::SPMManager.ancestors.include?(SPMManagerHook)

        ::SPMManager.prepend(SPMManagerHook)
      end

      # Once per install, from whichever hook runs first.
      def apply!(installer)
        return if @applied_to.equal?(installer)

        @applied_to = installer
        refuse_trunk_pods!(installer)
        # With `incremental_installation`, CocoaPods regenerates only the targets whose inputs changed and keeps the
        # rest of the projects as written last time. The podspecs put everything that decides the packages (pin,
        # switches, subspecs) into the spec, so a kept target already has the right packages and build settings.
        regenerated = installer.respond_to?(:generated_pod_targets) && installer.generated_pod_targets
        regenerated &&= regenerated.map(&:label)
        flattened = []
        registrations.each do |pod_name, registration|
          pod_targets = installer.pod_targets.select { |t| t.pod_name == pod_name }
          # Two static variants (app targets naming different subspecs) built into one shared folder would write the
          # same module map, Swift header and module, so each stays in its own folder.
          flatten = pod_targets.count(&:build_as_static_library?) == 1
          pod_targets.each do |pod_target|
            # Per pod target: two app targets naming different subspecs get separate variants of the pod.
            subspecs = pod_target.specs.map { |spec| spec.name.split('/', 2)[1] }.compact.uniq
            announce(pod_name, subspecs, registration[:notes])
            if regenerated && !regenerated.include?(pod_target.label)
              flattened << pod_target if flatten && pod_target.build_as_static_library?
              next
            end

            products = (registration[:products] + subspecs.flat_map { |s| registration[:subspecs].fetch(s, []) }).uniq
            packages = { CUSTOMERIO_IOS_URL => [{ 'kind' => 'exactVersion', 'version' => registration[:version] }, products] }
            if (subspecs & registration[:firebase_subspecs]).any?
              packages[FIREBASE_URL] = [FIREBASE_REQUIREMENT, %w[FirebaseMessaging]]
            end

            native_target = native_target_for(installer, pod_target)
            unless native_target.respond_to?(:package_product_dependencies)
              raise Pod::Informative, "#{pod_name}: couldn't find the Xcode target `#{pod_target.label}` in the " \
                                      'generated Pods projects to add customerio-ios to. Please report this ' \
                                      'with your Podfile: https://github.com/customerio/customerio-reactnative/issues'
            end
            link_packages(native_target, packages)
            if flatten && native_target.product_type == STATIC_LIBRARY
              native_target.build_configurations.each do |config|
                config.build_settings['CONFIGURATION_BUILD_DIR'] = '${PODS_CONFIGURATION_BUILD_DIR}'
              end
              flattened << pod_target
            else
              native_target.build_configurations.each do |config|
                paths = Array(config.build_settings['SWIFT_INCLUDE_PATHS'] || '$(inherited)').flat_map(&:split)
                config.build_settings['SWIFT_INCLUDE_PATHS'] = (paths + [SEARCH_PATH]).uniq
              end
            end
          end
        end
        rewrite_module_map_paths(installer, flattened) unless flattened.empty?
      end

      def refuse_trunk_pods!(installer)
        trunk = installer.pod_targets.map(&:pod_name).uniq.grep(TRUNK_POD).sort
        return if trunk.empty?

        raise Pod::Informative, <<~MSG
          customerio-reactnative 8 gets customerio-ios from its Swift package and can't be installed with customerio-ios's CocoaPods pods: #{trunk.join(', ')}.
          Remove the Podfile lines that add them, then run `pod install` again:
          - the app target needs nothing more for customerio-ios: customerio-reactnative links it. If your app got FirebaseMessaging through CioFirebaseWrapper, use `pod 'customerio-reactnative/fcm', :path => '../node_modules/customerio-reactnative'` (FirebaseMessaging from firebase-ios-sdk's Swift package) or add FirebaseMessaging yourself;
          - a Notification Service Extension uses `pod 'customerio-reactnative-richpush/apn'` (or `/fcm`) with `:path => '../node_modules/customerio-reactnative'`;
          - a Live Activity widget adds the Swift package #{CUSTOMERIO_IOS_URL} in Xcode with the LiveActivities_Attributes and LiveActivities_Templates products, Up to Next Major Version from the major version of cioNativeiOSSdkVersion in node_modules/customerio-reactnative/package.json (for example 5.0.0).
          Migration guide: https://github.com/customerio/customerio-reactnative/blob/main/docs/migrate-7-to-8.md
        MSG
      end

      # React Native's and Expo's autolinking take `<package folder name>.podspec`, else the first `*.podspec` in the
      # folder, which is this package's rich push podspec. So a package folder with another name (a `file:` link or a
      # workspace package) puts the rich push pod into the app instead of the SDK.
      def refuse_rich_push_in_app!(installer)
        installer.aggregate_targets.each do |aggregate_target|
          names = aggregate_target.pod_targets.map(&:pod_name)
          next unless names.include?('customerio-reactnative-richpush') && !names.include?('customerio-reactnative')
          next unless aggregate_target.user_targets.any? { |t| t.product_type == 'com.apple.product-type.application' }

          raise Pod::Informative, <<~MSG
            #{aggregate_target.label} installs customerio-reactnative-richpush, the Notification Service Extension pod, instead of customerio-reactnative.
            React Native's autolinking picks a package's podspec by its folder name and falls back to the first one it finds; this package's folder (#{File.realpath(File.expand_path('..', __dir__))}) isn't named customerio-reactnative. Install or link the package as a folder named customerio-reactnative (as `npm install customerio-reactnative` does), then run `pod install` again.
          MSG
        end
      end

      private

      def global(name)
        Kernel.eval(name) if Kernel.eval("defined?(#{name})")
      end

      def read_gradle_switches(package_root, app_root)
        script = 'process.stdout.write(JSON.stringify(require(process.argv[1]).readModuleSwitches(process.argv[2])))'
        plugin = File.join(package_root, 'spm', 'autolinking-plugin.js')
        output = IO.popen(['node', '-e', script, plugin, app_root], err: %i[child out], &:read)
        unless $?.success?
          raise Pod::Informative, "customerio-reactnative: couldn't read the module switches from " \
                                  "#{File.join(app_root, 'android', 'gradle.properties')} with Node.js:\n#{output}\n" \
                                  'Set them as Podfile globals instead, e.g. `$customerio_location_enabled = false` ' \
                                  'at the top of the Podfile.'
        end
        JSON.parse(output).slice(*SWITCHES.keys)
      end

      def announce(pod_name, subspecs, notes)
        subspecs.each do |subspec|
          note = notes[subspec]
          key = "#{pod_name}/#{subspec}"
          next if note.nil? || @announced[key]

          @announced[key] = true
          Pod::UI.warn("#{pod_name}: the `#{subspec}` subspec #{note}")
        end
      end

      # The pod target's Xcode target, in the main Pods project or a generate_multiple_pod_projects sub-project.
      def native_target_for(installer, pod_target)
        results = installer.target_installation_results&.pod_target_installation_results
        result = results && results[pod_target.label]
        return result.native_target if result

        ([installer.pods_project] + Array(installer.pod_target_subprojects)).compact.each do |project|
          target = project.targets.find { |t| t.name == pod_target.label }
          return target if target
        end
        nil
      end

      def link_packages(native_target, packages)
        project = native_target.project
        packages.each do |url, (requirement, products)|
          package = project.root_object.package_references.find { |p| p.respond_to?(:repositoryURL) && p.repositoryURL == url }
          unless package
            package = new_object(project, Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
            package.repositoryURL = url
            project.root_object.package_references << package
          end
          package.requirement = requirement

          native_target.package_product_dependencies
                       .select { |d| d.package == package && !products.include?(d.product_name) }
                       .each { |d| native_target.package_product_dependencies.delete(d) }
          products.each do |product|
            next if native_target.package_product_dependencies.any? { |d| d.package == package && d.product_name == product }

            dependency = new_object(project, Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
            dependency.package = package
            dependency.product_name = product
            native_target.package_product_dependencies << dependency
          end
        end
        (MANAGED_URLS - packages.keys).each { |url| unlink_package(native_target, url) }
      end

      # Removes a package this pod no longer uses (an app dropped the `fcm` subspec), from the target and, when no
      # other target uses it, from the project. Incremental installs keep sub-projects between runs.
      def unlink_package(native_target, url)
        project = native_target.project
        package = project.root_object.package_references.find { |p| p.respond_to?(:repositoryURL) && p.repositoryURL == url }
        return unless package

        native_target.package_product_dependencies.select { |d| d.package == package }
                     .each { |d| native_target.package_product_dependencies.delete(d) }
        used = project.targets.any? do |t|
          t.respond_to?(:package_product_dependencies) && t.package_product_dependencies.any? { |d| d.package == package }
        end
        project.root_object.package_references.delete(package) unless used
      end

      # CocoaPods' ID generator can hand out an ID already in use during post_install; probe for a free one.
      def new_object(project, klass)
        uuid = project.generate_uuid
        uuid = project.generate_uuid while project.objects_by_uuid.key?(uuid)
        object = klass.new(project, uuid)
        object.initialize_defaults
        object
      end

      # A static-library pod built into the shared products folder leaves its module map at `<module>.modulemap`
      # instead of `<label>/<module>.modulemap`; point the app targets' flags there. Edits the in-memory xcconfigs, as
      # React Native does, because later post_install steps save the same objects.
      def rewrite_module_map_paths(installer, pod_targets)
        installer.aggregate_targets.each do |aggregate_target|
          aggregate_target.xcconfigs.each do |config_name, config_file|
            changed = false
            %w[OTHER_CFLAGS OTHER_SWIFT_FLAGS].each do |key|
              value = config_file.attributes[key]
              next unless value

              updated = pod_targets.reduce(value) do |acc, t|
                acc.gsub("${PODS_CONFIGURATION_BUILD_DIR}/#{t.label}/#{t.product_module_name}.modulemap",
                         "${PODS_CONFIGURATION_BUILD_DIR}/#{t.product_module_name}.modulemap")
              end
              next if updated == value

              config_file.attributes[key] = updated
              changed = true
            end
            config_file.save_as(aggregate_target.xcconfig_path(config_name)) if changed
          end
        end
      end
    end

    module InstallerHook
      private

      # CocoaPods' own checks would otherwise reject some trunk pods first (CioFirebaseWrapper defines no module
      # map), with a message that says nothing about what replaces them.
      def validate_targets
        CustomerIO::SwiftPackages.refuse_trunk_pods!(self)
        CustomerIO::SwiftPackages.refuse_rich_push_in_app!(self)
        super
      end

      # The Podfile's post_install runs React Native's, which normally calls SPMManagerHook first.
      def run_podfile_post_install_hooks
        super
        CustomerIO::SwiftPackages.apply!(self)
      end
    end

    # Takes this package's pods out of React Native's SPMManager before it runs, then wires them in.
    module SPMManagerHook
      def apply_on_post_install(installer)
        CustomerIO::SwiftPackages.registrations.each_key { |name| @dependencies_by_pod&.delete(name) }
        super
        CustomerIO::SwiftPackages.apply!(installer)
      end
    end
  end
end
