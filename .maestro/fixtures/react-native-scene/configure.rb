require 'xcodeproj'

# Usage: configure.rb <project> <app name> [scene|appdelegate] [apn|fcm]
# Adds the scene host's SceneDelegate to the app target, and the FCM app's GoogleService-Info.plist to its
# resources.
project_path, app_name, lifecycle, push_provider = ARGV
project = Xcodeproj::Project.open(project_path)
target = project.targets.find { |candidate| candidate.name == app_name }
raise "missing application target #{app_name}" unless target

group = project.main_group.find_subpath(app_name, true)
if (lifecycle || 'scene') == 'scene'
  scene_delegate = group.files.find { |file| File.basename(file.path) == 'SceneDelegate.swift' }
  scene_delegate ||= group.new_file("#{app_name}/SceneDelegate.swift")
  target.source_build_phase.add_file_reference(scene_delegate, true)
end
if push_provider == 'fcm'
  firebase_config = group.files.find { |file| File.basename(file.path) == 'GoogleService-Info.plist' }
  firebase_config ||= group.new_file("#{app_name}/GoogleService-Info.plist")
  target.resources_build_phase.add_file_reference(firebase_config, true)
end
project.save
