#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "pathname"
require "xcodeproj"

REPO_ROOT = File.expand_path("..", __dir__)
IOS_ROOT = File.join(REPO_ROOT, "ios")
PROJECT_PATH = File.join(IOS_ROOT, "Runner.xcodeproj")

HOST_TARGET_NAME = "Runner"
EXTENSION_TARGET_NAME = "CampusWidgetExtension"
EXTENSION_GROUP_NAME = "CampusWidgetExtension"
APP_GROUP = "group.edu.zjxu.jxucampushub"
KEYCHAIN_SHARED_GROUP = "$(AppIdentifierPrefix)edu.zjxu.jxucampushub.shared"

WIDGET_SOURCE_PATH = File.join(
  IOS_ROOT,
  "CampusWidgetExtension",
  "CampusWidget.swift"
)

CHANNEL_SOURCE_PATH = File.join(
  IOS_ROOT,
  "Runner",
  "WidgetChannelHandler.swift"
)

EXTENSION_INFO_PLIST = <<~PLIST
  <?xml version="1.0" encoding="UTF-8"?>
  <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
    "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
  <plist version="1.0">
  <dict>
      <key>CFBundleDevelopmentRegion</key>
      <string>$(DEVELOPMENT_LANGUAGE)</string>
      <key>CFBundleDisplayName</key>
      <string>嘉兴大学</string>
      <key>CFBundleExecutable</key>
      <string>$(EXECUTABLE_NAME)</string>
      <key>CFBundleIdentifier</key>
      <string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
      <key>CFBundleInfoDictionaryVersion</key>
      <string>6.0</string>
      <key>CFBundleName</key>
      <string>$(PRODUCT_NAME)</string>
      <key>CFBundlePackageType</key>
      <string>XPC!</string>
      <key>CFBundleShortVersionString</key>
      <string>$(MARKETING_VERSION)</string>
      <key>CFBundleVersion</key>
      <string>$(CURRENT_PROJECT_VERSION)</string>
      <key>NSExtension</key>
      <dict>
          <key>NSExtensionPointIdentifier</key>
          <string>com.apple.widgetkit-extension</string>
      </dict>
  </dict>
  </plist>
PLIST

EXTENSION_ENTITLEMENTS = <<~PLIST
  <?xml version="1.0" encoding="UTF-8"?>
  <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN"
    "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
  <plist version="1.0">
  <dict>
      <key>com.apple.security.application-groups</key>
      <array>
          <string>#{APP_GROUP}</string>
      </array>
      <key>keychain-access-groups</key>
      <array>
          <string>#{KEYCHAIN_SHARED_GROUP}</string>
      </array>
  </dict>
  </plist>
PLIST

def relative_to(base, path)
  Pathname
    .new(path)
    .relative_path_from(Pathname.new(base))
    .to_s
end

def expand_build_path(value, base)
  normalized = value.to_s
  normalized = normalized.gsub("$(SRCROOT)", base)
  normalized = normalized.gsub("$(PROJECT_DIR)", base)

  if normalized.include?("$(")
    return File.join(base, "Runner", "Runner.entitlements")
  end

  File.expand_path(normalized, base)
end

def ensure_group(root_group, relative_directory)
  current = root_group

  relative_directory
    .split("/")
    .reject(&:empty?)
    .each do |component|
      child = current.groups.find do |group|
        group.path == component || group.name == component
      end

      child ||= current.new_group(component, component)
      current = child
    end

  current
end

def ensure_file_reference(group, file_name)
  existing = group.files.find do |file|
    file.path == file_name || file.name == file_name
  end

  existing || group.new_file(file_name)
end

def add_source_to_target(target, file_reference)
  already_added = target.source_build_phase.files.any? do |build_file|
    build_file.file_ref == file_reference
  end

  target.source_build_phase.add_file_reference(file_reference) unless already_added
end

def add_system_framework(project, target, framework_name)
  framework_path = "System/Library/Frameworks/#{framework_name}.framework"

  file_reference = project.frameworks_group.files.find do |file|
    file.path == framework_path || file.name == "#{framework_name}.framework"
  end

  file_reference ||= project.frameworks_group.new_file(
    framework_path,
    :sdk_root
  )

  already_linked = target.frameworks_build_phase.files.any? do |build_file|
    build_file.file_ref == file_reference
  end

  target.frameworks_build_phase.add_file_reference(
    file_reference
  ) unless already_linked
end

def write_if_missing(path, content)
  return if File.file?(path)

  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, content)
end

def ensure_app_group_entitlement(path)
  FileUtils.mkdir_p(File.dirname(path))

  plist = if File.file?(path)
            Xcodeproj::Plist.read_from_path(path)
          else
            {}
          end

  groups = Array(plist["com.apple.security.application-groups"])
  groups = groups.map(&:to_s).reject(&:empty?).uniq
  groups << APP_GROUP unless groups.include?(APP_GROUP)
  plist["com.apple.security.application-groups"] = groups

  keychain_groups = Array(plist["keychain-access-groups"])
  keychain_groups = keychain_groups.map(&:to_s).reject(&:empty?).uniq
  unless keychain_groups.include?(KEYCHAIN_SHARED_GROUP)
    keychain_groups << KEYCHAIN_SHARED_GROUP
  end
  plist["keychain-access-groups"] = keychain_groups

  Xcodeproj::Plist.write_to_path(plist, path)
end

def remove_existing_extension(project, host_target)
  extension_target = project.targets.find do |target|
    target.name == EXTENSION_TARGET_NAME
  end

  unless extension_target
    puts "CampusWidgetExtension is already absent"
    return
  end

  host_target.dependencies.delete_if do |dependency|
    dependency.target == extension_target
  end

  host_target.build_phases.each do |phase|
    next unless phase.respond_to?(:files)

    phase.files.delete_if do |build_file|
      build_file.file_ref == extension_target.product_reference
    end
  end

  project.remove_target(extension_target)
  project.save
  puts "CampusWidgetExtension removed from Runner.xcodeproj"
end

abort "Missing #{PROJECT_PATH}" unless File.directory?(PROJECT_PATH)
abort "Missing #{WIDGET_SOURCE_PATH}" unless File.file?(WIDGET_SOURCE_PATH)
abort "Missing #{CHANNEL_SOURCE_PATH}" unless File.file?(CHANNEL_SOURCE_PATH)

project = Xcodeproj::Project.open(PROJECT_PATH)

host_target = project.targets.find do |target|
  target.name == HOST_TARGET_NAME
end

abort "Runner target was not found" unless host_target

runner_group = ensure_group(project.main_group, "Runner")
["WidgetChannelHandler.swift", "CalendarSyncChannelHandler.swift"].each do |swift_name|
  swift_path = File.join(IOS_ROOT, "Runner", swift_name)
  next unless File.exist?(swift_path)
  ref = ensure_file_reference(runner_group, swift_name)
  add_source_to_target(host_target, ref)
end

if ARGV.include?("--disable")
  remove_existing_extension(project, host_target)
  project.save
  exit 0
end

extension_target = project.targets.find do |target|
  target.name == EXTENSION_TARGET_NAME
end

extension_target ||= project.new_target(
  :app_extension,
  EXTENSION_TARGET_NAME,
  :ios,
  "15.5"
)

extension_group = ensure_group(
  project.main_group,
  EXTENSION_GROUP_NAME
)

extension_source = ensure_file_reference(
  extension_group,
  "CampusWidget.swift"
)

extension_info = ensure_file_reference(
  extension_group,
  "Info.plist"
)

extension_entitlements = ensure_file_reference(
  extension_group,
  "CampusWidgetExtension.entitlements"
)

write_if_missing(
  File.join(IOS_ROOT, EXTENSION_GROUP_NAME, "Info.plist"),
  EXTENSION_INFO_PLIST
)

write_if_missing(
  File.join(
    IOS_ROOT,
    EXTENSION_GROUP_NAME,
    "CampusWidgetExtension.entitlements"
  ),
  EXTENSION_ENTITLEMENTS
)

add_source_to_target(extension_target, extension_source)

pubspec_path = File.join(REPO_ROOT, "pubspec.yaml")
pubspec_version = if File.file?(pubspec_path)
                    File.read(pubspec_path)[/^version:\s*([^\s]+)/, 1].to_s
                  else
                    ""
                  end
marketing_version, build_number = pubspec_version.split("+", 2)
marketing_version = "1.0.0" if marketing_version.to_s.empty?
build_number = "1" if build_number.to_s.empty?

extension_target.build_configurations.each do |configuration|
  settings = configuration.build_settings

  settings["PRODUCT_NAME"] = "$(TARGET_NAME)"
  settings["PRODUCT_BUNDLE_IDENTIFIER"] =
    "edu.zjxu.jxucampushub.widget"
  settings["MARKETING_VERSION"] = marketing_version
  settings["CURRENT_PROJECT_VERSION"] = build_number
  settings["INFOPLIST_FILE"] =
    "#{EXTENSION_GROUP_NAME}/Info.plist"
  settings["CODE_SIGN_ENTITLEMENTS"] =
    "#{EXTENSION_GROUP_NAME}/CampusWidgetExtension.entitlements"
  settings["IPHONEOS_DEPLOYMENT_TARGET"] = "15.5"
  settings["SWIFT_VERSION"] = "5.0"
  settings["APPLICATION_EXTENSION_API_ONLY"] = "YES"
  settings["SKIP_INSTALL"] = "YES"
  settings["TARGETED_DEVICE_FAMILY"] = "1,2"
  settings["GENERATE_INFOPLIST_FILE"] = "NO"
end

add_system_framework(project, extension_target, "WidgetKit")
add_system_framework(project, extension_target, "SwiftUI")

host_target.build_configurations.each do |configuration|
  current = configuration.build_settings["CODE_SIGN_ENTITLEMENTS"]
  relative_path = if current.to_s.empty?
                    "Runner/Runner.entitlements"
                  else
                    current.to_s
                  end

  entitlement_path = expand_build_path(relative_path, IOS_ROOT)
  ensure_app_group_entitlement(entitlement_path)

  configuration.build_settings["CODE_SIGN_ENTITLEMENTS"] =
    relative_to(IOS_ROOT, entitlement_path)

  entitlement_group = ensure_group(
    project.main_group,
    File.dirname(relative_to(IOS_ROOT, entitlement_path))
  )

  ensure_file_reference(
    entitlement_group,
    File.basename(entitlement_path)
  )
end

embed_phase = host_target.build_phases.find do |phase|
  phase.is_a?(Xcodeproj::Project::Object::PBXCopyFilesBuildPhase) &&
    phase.name == "Embed App Extensions"
end

embed_phase ||= host_target.new_copy_files_build_phase(
  "Embed App Extensions"
)

embed_phase.dst_subfolder_spec = "13"
embed_phase.dst_path = ""

# Xcode 15+ reports "Cycle inside Runner" if Embed App Extensions runs after
# Flutter's "Thin Binary" script phase (which declares Info.plist as an input).
thin_binary_index = host_target.build_phases.index do |phase|
  phase.respond_to?(:name) && phase.name == "Thin Binary"
end
if thin_binary_index
  embed_index = host_target.build_phases.index(embed_phase)
  if embed_index && embed_index > thin_binary_index
    host_target.build_phases.delete(embed_phase)
    host_target.build_phases.insert(thin_binary_index, embed_phase)
  end
end

unless embed_phase.files.any? do |build_file|
  build_file.file_ref == extension_target.product_reference
end
  build_file = embed_phase.add_file_reference(
    extension_target.product_reference
  )

  build_file.settings = {
    "ATTRIBUTES" => [
      "RemoveHeadersOnCopy",
      "CodeSignOnCopy",
    ],
  }
end

unless host_target.dependencies.any? do |dependency|
  dependency.target == extension_target
end
  host_target.add_dependency(extension_target)
end

project.save

puts "CampusWidgetExtension mounted successfully"
puts "App Group: #{APP_GROUP}"
