# frozen_string_literal: true

require 'json'
require 'pathname'

# The podspecs can reach this file through different paths (a pnpm or symlinked node_modules and its real path), and
# Ruby 2.6 loads it once per path. Keep the first copy: its registrations, constants and hooks.
return if defined?(CustomerIO::SwiftPackages)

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
    SEARCH_PATH = '${SYMROOT}/${CONFIGURATION}${EFFECTIVE_PLATFORM_NAME}/'
    # Where a flattened static-library pod target builds (CocoaPods' shared products folder).
    SHARED_FOLDER = '${PODS_CONFIGURATION_BUILD_DIR}'
    STATIC_LIBRARY = 'com.apple.product-type.library.static'
    SWITCHES = {
      'location' => '$customerio_location_enabled',
      'geofence' => '$customerio_geofence_enabled',
      'liveActivities' => '$customerio_live_activities_enabled',
      'pushProvider' => '$customerio_push_provider',
    }.freeze
    # Push provider (7.x subspec name) => customerio-ios products. `fcm` also brings the FirebaseMessaging pod (in
    # the podspec); `fcm-core` uses the app's own.
    PUSH_PRODUCTS = {
      'apn' => %w[MessagingPushAPN],
      'fcm' => %w[MessagingPushFCM CioFirebaseWrapper],
      'fcm-core' => %w[MessagingPushFCM CioFirebaseWrapper],
    }.freeze
    # customerio-ios's own CocoaPods pods (on trunk up to 5.3.2), which never install alongside its Swift package.
    TRUNK_POD = /\A(CustomerIO[A-Za-z]*|CioFirebaseWrapper)\z/
    # Trunk pods an app target may have used for an optional module or push provider => what turns it on in 8.0.
    # Removing such a pod alone takes the module or provider out of the app.
    FCM_SWITCH = "FCM push: the `fcm` subspec (adds the FirebaseMessaging pod, as 7.x did), `fcm-core` (your app's own " \
                 "FirebaseMessaging) or `$customerio_push_provider = 'fcm'` (or 'fcm-core')"
    POD_SWITCHES = {
      'CustomerIOLocation' => 'location: the `location` subspec or `$customerio_location_enabled = true`',
      'CustomerIOLocationGeofence' => 'geofence: the `geofence` subspec or `$customerio_geofence_enabled = true`',
      'CustomerIOLiveActivities' => 'live activities: the `liveactivities` subspec or `$customerio_live_activities_enabled = true`',
      'CustomerIOMessagingPushAPN' => "APN push: the `apn` subspec or `$customerio_push_provider = 'apn'`",
      'CustomerIOMessagingPushFCM' => FCM_SWITCH,
      'CioFirebaseWrapper' => FCM_SWITCH,
    }.freeze
    FIREBASE_GUIDE = 'https://github.com/customerio/customerio-reactnative/blob/main/docs/move-fcm-to-firebase-13.md'
    FCM_NOTE = 'customerio-reactnative: `fcm` keeps working with the FirebaseMessaging pod, whose last release is ' \
               '12.19.0 and gets no further Firebase fixes. To move to Firebase 13, use `fcm-core` with ' \
               "FirebaseMessaging from Firebase's Swift package: #{FIREBASE_GUIDE}"
    # Below 0.79, React Native doesn't register the SDK's TurboModules on iOS, so the app builds and the SDK does
    # nothing there.
    MINIMUM_REACT_NATIVE = [0, 79].freeze
    # The private CocoaPods installer steps InstallerHook overrides. CocoaPods 1.13 to 1.17 have both.
    INSTALLER_STEPS = %i[validate_targets run_podfile_post_install_hooks].freeze

    @registrations = {}

    class << self
      attr_reader :registrations

      # The optional module switches and push provider from Podfile globals (the Expo plugin writes them); a 7.x
      # subspec adds to these. Never from android/gradle.properties, which only React Native's SwiftPM mode reads: 7.x
      # apps set its location and geofence keys for Android alone. Geofence implies location.
      def module_switches
        switches = SWITCHES.to_h do |key, name|
          value = global(name).to_s.strip.downcase
          key == 'pushProvider' ? [key, (value unless value.empty?)] : [key, %w[true y 1].include?(value)]
        end
        if switches['pushProvider'] && !PUSH_PRODUCTS.key?(switches['pushProvider'])
          raise Pod::Informative, "customerio-reactnative: `$customerio_push_provider = #{switches['pushProvider'].inspect}` " \
                                  "isn't a push provider. Use 'apn', 'fcm' (adds FirebaseMessaging) or 'fcm-core' (your " \
                                  "app's own FirebaseMessaging), or leave it unset for no push provider."
        end
        switches['location'] ||= switches['geofence']
        switches
      end

      # Called from a podspec, with its spec or its name (a pod that doesn't go through React Native's
      # `spm_dependency`).
      # - products: customerio-ios products the pod always links
      # - subspecs: subspec name => customerio-ios products it adds
      # - push_provider: the provider the switches chose (a key of PUSH_PRODUCTS), checked against the subspecs'
      # - no_push_products: products a pod target gets when neither the switches nor its subspecs choose a provider
      def register(spec_or_name, version:, products:, subspecs: {}, push_provider: nil, no_push_products: [])
        name = spec_or_name.is_a?(String) ? spec_or_name : spec_or_name.name
        @registrations[name] = {
          version: version, products: products, subspecs: subspecs, push_provider: push_provider,
          no_push_products: no_push_products,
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
        if defined?(::Pod::Installer)
          missing_steps = INSTALLER_STEPS.reject { |step| ::Pod::Installer.private_method_defined?(step) }
          if missing_steps.empty?
            ::Pod::Installer.prepend(InstallerHook) unless ::Pod::Installer.ancestors.include?(InstallerHook)
          elsif !defined?(::SPMManager)
            # Raised while CocoaPods evaluates the podspec: no later step of this install is known to run our code.
            version = defined?(::Pod::VERSION) ? ::Pod::VERSION : 'this version'
            raise Pod::Informative, "customerio-reactnative can't add customerio-ios to its pods with CocoaPods " \
                                    "#{version}: its installer has no #{missing_steps.map { |s| "`#{s}`" }.join(' or ')} " \
                                    "step, and React Native's SPMManager (behind `spm_dependency`) isn't loaded. " \
                                    'The build would then fail with `No such module` for customerio-ios modules. Use ' \
                                    'CocoaPods 1.13 to 1.17 (React Native excludes 1.15.0 and 1.15.1), or report ' \
                                    'this with your CocoaPods version: https://github.com/customerio/customerio-reactnative/issues'
          end
        end
        return unless defined?(::SPMManager)
        return if ::SPMManager.ancestors.include?(SPMManagerHook)

        ::SPMManager.prepend(SPMManagerHook)
      end

      # `use_react_native!` exports REACT_NATIVE_PATH while CocoaPods reads the Podfile (relative to the Podfile's
      # folder or absolute, depending on the React Native version), and React Native's pod scripts read its version
      # from the package.json there. That's why this runs from the install hooks: React Native's autolinking
      # evaluates the podspec before `use_react_native!`. Major and minor only, so release candidates and nightlies of
      # a supported version pass. An install without the SDK's own pod (an extension's rich push pod) isn't checked.
      def refuse_unsupported_react_native!(installer, react_native_path = ENV['REACT_NATIVE_PATH'], podfile_folder = nil)
        return if react_native_path.to_s.empty?
        return unless installer.pod_targets.any? { |t| t.pod_name == 'customerio-reactnative' }

        path = Pathname.new(react_native_path)
        path = Pathname.new(podfile_folder || ::Pod::Config.instance.installation_root) + path if path.relative?
        version = JSON.parse(File.read(path + 'package.json'))['version'].to_s
        return if (version.split('.').first(2).map(&:to_i) <=> MINIMUM_REACT_NATIVE) >= 0

        minimum = MINIMUM_REACT_NATIVE.join('.')
        raise Pod::Informative, "customerio-reactnative needs React Native #{minimum} or later on iOS, and this app has " \
                                "React Native #{version}. Before #{minimum}, React Native doesn't register the SDK's " \
                                'native modules, so the app would build and the SDK would do nothing on iOS. Update ' \
                                'React Native (Expo SDK 53 or later for Expo apps), then run `pod install` again.'
      end

      # With `incremental_installation`, CocoaPods keeps a target whose inputs didn't change, but whether apply!
      # flattens a static target depends on how many static variants of its pod the install has. When a target in the
      # last generated project was flattened the other way (one static variant became two, or two became one), its kept
      # copy and the regenerated xcconfigs would point at different module map folders. This asks CocoaPods to
      # regenerate every target for this install, as `pod install --clean-install` does.
      def regenerate_if_flattening_changed!(installer)
        return unless installer.podfile.installation_options.incremental_installation
        return if installer.clean_install

        projects = {}
        changed = registrations.keys.flat_map do |pod_name|
          pod_targets = installer.pod_targets.select { |t| t.pod_name == pod_name }
          flatten = pod_targets.count(&:build_as_static_library?) == 1
          pod_targets.select do |pod_target|
            was_flattened = flattened_last_time(installer.sandbox, pod_target, projects)
            !was_flattened.nil? && was_flattened != (flatten && pod_target.build_as_static_library?)
          end
        end
        return if changed.empty?

        ::Pod::UI.message "customerio-reactnative: #{changed.map(&:label).join(', ')} moves between its own build " \
                          'folder and the shared one, so every pod target is regenerated.'
        installer.clean_install = true
      end

      # Once per install, from whichever hook runs first.
      def apply!(installer)
        return if @applied_to.equal?(installer)

        @applied_to = installer
        refuse_unsupported_react_native!(installer)
        refuse_trunk_pods!(installer)
        refuse_conflicting_push!(installer)
        warn_about_two_firebase_messaging_sources(installer)
        note_fcm(installer)
        # With `skip_pods_project_generation`, CocoaPods generates no projects, so whatever builds the pods adds the
        # package (docs/migrate-7-to-8.md). Not keyed on a nil pods_project: an incremental generate_multiple_pod_projects
        # install can regenerate pod sub-projects while keeping the main project.
        return if installer.podfile.installation_options.skip_pods_project_generation?

        # With `incremental_installation`, CocoaPods regenerates only the targets whose inputs changed and keeps the
        # rest of the projects as written last time. The podspecs put everything that decides the packages (pin,
        # switches, subspecs) into the spec, so a kept target already has the right packages and build settings. Whether
        # a static target is flattened isn't one of those inputs; regenerate_if_flattening_changed! (before CocoaPods
        # analyzes its cache) makes CocoaPods regenerate everything when it changes, so a kept target is flattened
        # exactly when the decision below says so.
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
            if regenerated && !regenerated.include?(pod_target.label)
              flattened << pod_target if flatten && pod_target.build_as_static_library?
              next
            end

            products = registration[:products] + subspecs.flat_map { |s| registration[:subspecs].fetch(s, []) }
            products += registration[:no_push_products] unless registration[:push_provider] || (subspecs & PUSH_PRODUCTS.keys).any?
            products.uniq!

            native_target = native_target_for(installer, pod_target)
            unless native_target.respond_to?(:package_product_dependencies)
              raise Pod::Informative, "#{pod_name}: couldn't find the Xcode target `#{pod_target.label}` in the " \
                                      'generated Pods projects to add customerio-ios to. Please report this ' \
                                      'with your Podfile: https://github.com/customerio/customerio-reactnative/issues'
            end
            link_customerio_ios(native_target, { 'kind' => 'exactVersion', 'version' => registration[:version] }, products)
            if flatten && native_target.product_type == STATIC_LIBRARY
              native_target.build_configurations.each do |config|
                config.build_settings['CONFIGURATION_BUILD_DIR'] = SHARED_FOLDER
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

        switches = trunk.map { |pod| POD_SWITCHES[pod] }.compact.uniq
        unless switches.empty?
          switches = "- in the app target, turn on what these pods brought, or it leaves the app. Use a subspec " \
                     "(`pod 'customerio-reactnative/<subspec>', :path => '../node_modules/customerio-reactnative'`) or a " \
                     "global at the top of the Podfile:\n#{switches.map { |line| "  - #{line}\n" }.join}"
        end
        raise Pod::Informative, <<~MSG
          customerio-reactnative 8 gets customerio-ios from its Swift package and can't be installed with customerio-ios's CocoaPods pods: #{trunk.join(', ')}.
          Remove the Podfile lines that add them, then run `pod install` again:
          #{Array(switches).join}- customerio-ios's other pods need nothing more in the app target: customerio-reactnative links customerio-ios;
          - a Notification Service Extension uses `pod 'customerio-reactnative-richpush/apn'` (or `/fcm`) with `:path => '../node_modules/customerio-reactnative'`;
          - a Live Activity widget adds the Swift package #{CUSTOMERIO_IOS_URL} in Xcode with the LiveActivities_Attributes and LiveActivities_Templates products, Up to Next Major Version from the major version of cioNativeiOSSdkVersion in node_modules/customerio-reactnative/package.json (for example 5.0.0).
          Migration guide: https://github.com/customerio/customerio-reactnative/blob/main/docs/migrate-7-to-8.md
        MSG
      end

      # APN and FCM can't both be linked: their push handling would compete, as 7.x's subspecs couldn't resolve either.
      def refuse_conflicting_push!(installer)
        registrations.each do |pod_name, registration|
          installer.pod_targets.select { |t| t.pod_name == pod_name }.each do |pod_target|
            subspecs = pod_target.specs.map { |spec| spec.name.split('/', 2)[1] }.compact
            providers = ((subspecs & PUSH_PRODUCTS.keys) + [registration[:push_provider]].compact).uniq
            next unless providers.include?('apn') && (providers & %w[fcm fcm-core]).any?

            raise Pod::Informative, "#{pod_target.label} asks for both APN and FCM push (#{providers.sort.join(', ')}, " \
                                    'from its subspecs and `$customerio_push_provider`). Choose one push provider.'
          end
        end
      end

      # Firebase publishes no FirebaseMessaging pod after 12.19.0, so say where Firebase 13 is, once per install.
      def note_fcm(installer)
        subspec = installer.pod_targets.any? do |t|
          t.pod_name == 'customerio-reactnative' && t.specs.any? { |spec| spec.name == 'customerio-reactnative/fcm' }
        end
        ::Pod::UI.warn FCM_NOTE if subspec || registrations.dig('customerio-reactnative', :push_provider) == 'fcm'
      end

      # Per app target: FirebaseMessaging from a pod and from Firebase's Swift package links two copies of Firebase,
      # which the Objective-C runtime reports as duplicate classes. The likeliest way in is adding the package in Xcode
      # while the Podfile still names `fcm`.
      def warn_about_two_firebase_messaging_sources(installer)
        installer.aggregate_targets.each do |aggregate_target|
          sdk = aggregate_target.pod_targets.find { |t| t.pod_name == 'customerio-reactnative' }
          next unless sdk && aggregate_target.pod_targets.any? { |t| t.pod_name == 'FirebaseMessaging' }
          # The app target's own package products, and its pods' (React Native Firebase 27 links Firebase's package on
          # its pod targets).
          linking = aggregate_target.user_targets + aggregate_target.pod_targets.map { |t| native_target_for(installer, t) }
          package = linking.any? do |target|
            target.respond_to?(:package_product_dependencies) &&
              target.package_product_dependencies.any? { |d| d.product_name == 'FirebaseMessaging' }
          end
          next unless package

          subspecs = sdk.specs.map { |spec| spec.name.split('/', 2)[1] }
          fix = if subspecs.include?('fcm') || registrations.dig('customerio-reactnative', :push_provider) == 'fcm'
                  "customerio-reactnative's `fcm` subspec (or `$customerio_push_provider = 'fcm'`) brings the pod. Use " \
                    "`fcm-core` instead, which leaves FirebaseMessaging to your app, and remove any " \
                    "`pod 'FirebaseMessaging'` line of your own"
                else
                  'Remove one of them: the package product from the app target, or the pod (a `pod ' \
                    "'FirebaseMessaging'` line, or a library that brings it, such as React Native Firebase 26 with " \
                    '`$RNFirebaseDisableSPM = true`)'
                end
          ::Pod::UI.warn "#{aggregate_target.user_targets.map(&:name).join(', ')} gets FirebaseMessaging both as a pod and " \
                         "from Firebase's Swift package, which links two copies of Firebase. #{fix}. See #{FIREBASE_GUIDE}"
        end
      end

      # React Native's and Expo's autolinking take `<package folder name>.podspec`, else the first `*.podspec` in the
      # folder, which is this package's rich push podspec. So a package folder with another name (a `file:` link or a
      # workspace package) puts the rich push pod into the app, instead of the SDK or next to a Podfile's own SDK line,
      # where its APN product would join the app's push provider.
      def refuse_rich_push_in_app!(installer)
        installer.aggregate_targets.each do |aggregate_target|
          next unless aggregate_target.pod_targets.any? { |t| t.pod_name == 'customerio-reactnative-richpush' }
          next unless aggregate_target.user_targets.any? { |t| t.product_type == 'com.apple.product-type.application' }

          raise Pod::Informative, <<~MSG
            #{aggregate_target.label} installs customerio-reactnative-richpush, the Notification Service Extension pod, into an app target.
            React Native's autolinking picks a package's podspec by its folder name and falls back to the first one it finds; this package's folder (#{root = File.realpath(File.expand_path('..', __dir__))}) isn't named customerio-reactnative. Install or link the package as a folder named customerio-reactnative (as `npm install customerio-reactnative` does). Expo apps must, since Expo's autolinking doesn't read react-native.config.js, and Expo goes by the real folder: a link named customerio-reactnative that points at a folder with another name doesn't help, so install the package from npm, or run `npm pack` in its folder and install the .tgz it makes. Other apps can instead name the podspec, by its absolute path, in react-native.config.js:
              dependencies: { 'customerio-reactnative': { platforms: { ios: { podspecPath: '#{File.join(root, 'customerio-reactnative.podspec')}' } } } }
            Then run `pod install` again.
          MSG
        end
      end

      private

      def global(name)
        Kernel.eval(name) if Kernel.eval("defined?(#{name})")
      end

      # Whether the pod target's native target in the last generated project built into the shared folder; nil when
      # there's no such target. incremental_installation requires generate_multiple_pod_projects, so each pod has its
      # own project.
      def flattened_last_time(sandbox, pod_target, projects)
        path = sandbox.pod_target_project_path(pod_target.project_name).to_s
        return nil unless File.exist?(path)

        project = projects[path] ||= Xcodeproj::Project.open(path)
        native_target = project.targets.find { |t| t.name == pod_target.label }
        return nil unless native_target

        native_target.build_configurations.any? { |config| config.build_settings['CONFIGURATION_BUILD_DIR'] == SHARED_FOLDER }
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

      def link_customerio_ios(native_target, requirement, products)
        project = native_target.project
        package = project.root_object.package_references.find do |p|
          p.respond_to?(:repositoryURL) && p.repositoryURL == CUSTOMERIO_IOS_URL
        end
        unless package
          package = new_object(project, Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
          package.repositoryURL = CUSTOMERIO_IOS_URL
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

      # CocoaPods' ID generator can hand out an ID already in use during post_install; probe for a free one.
      def new_object(project, klass)
        uuid = project.generate_uuid
        uuid = project.generate_uuid while project.objects_by_uuid.key?(uuid)
        object = klass.new(project, uuid)
        object.initialize_defaults
        object
      end

      # A static-library pod built into the shared products folder leaves its module map at `<module>.modulemap`
      # instead of `<label>/<module>.modulemap`. Every xcconfig that points at the old path follows it: the app targets'
      # and those of pods that depend on this one. CocoaPods wrote them before post_install and doesn't write them
      # again. The app targets' in-memory xcconfigs change too, as React Native edits them, because later post_install
      # steps save those objects; its steps for pod targets read the files.
      def rewrite_module_map_paths(installer, pod_targets)
        flattened = lambda do |text|
          pod_targets.reduce(text) do |acc, t|
            acc.gsub("${PODS_CONFIGURATION_BUILD_DIR}/#{t.label}/#{t.product_module_name}.modulemap",
                     "${PODS_CONFIGURATION_BUILD_DIR}/#{t.product_module_name}.modulemap")
          end
        end
        installer.aggregate_targets.each do |aggregate_target|
          aggregate_target.xcconfigs.each do |config_name, config_file|
            changed = false
            %w[OTHER_CFLAGS OTHER_SWIFT_FLAGS].each do |key|
              value = config_file.attributes[key]
              updated = value && flattened.call(value)
              next if updated == value

              config_file.attributes[key] = updated
              changed = true
            end
            config_file.save_as(aggregate_target.xcconfig_path(config_name)) if changed
          end
        end
        # `base:` keeps the sandbox path literal: a project folder with `[`, `]`, `{` or `*` in its name isn't a pattern.
        root = installer.sandbox.target_support_files_root.to_s
        Dir.glob('*/*.xcconfig', base: root).each do |relative|
          path = File.join(root, relative)
          text = File.read(path)
          updated = flattened.call(text)
          File.write(path, updated) unless updated == text
        end
      end
    end

    module InstallerHook
      private

      # CocoaPods' own checks would otherwise reject some trunk pods first (CioFirebaseWrapper defines no module
      # map), with a message that says nothing about what replaces them.
      def validate_targets
        CustomerIO::SwiftPackages.refuse_unsupported_react_native!(self)
        CustomerIO::SwiftPackages.refuse_trunk_pods!(self)
        CustomerIO::SwiftPackages.refuse_rich_push_in_app!(self)
        CustomerIO::SwiftPackages.refuse_conflicting_push!(self)
        super
        CustomerIO::SwiftPackages.regenerate_if_flattening_changed!(self)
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
