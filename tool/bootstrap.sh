#!/usr/bin/env bash
# Generates the boilerplate native projects (Gradle wrapper, Xcode project, icons,
# storyboards, ...) with `flutter create`, while guaranteeing that our hand-written
# files are NOT overwritten. Idempotent: safe to run locally and in CI.
set -euo pipefail
cd "$(dirname "$0")/.."

KEEP=(
  pubspec.yaml
  lib/main.dart
  lib/app.dart
  test/widget_test.dart
  android/app/src/main/AndroidManifest.xml
  android/app/src/main/kotlin/dev/learn/tubelearn/MainActivity.kt
  ios/Runner/Info.plist
  ios/Runner/AppDelegate.swift
  ios/Podfile
)

tmp="$(mktemp -d)"
for f in "${KEEP[@]}"; do mkdir -p "$tmp/$(dirname "$f")"; cp "$f" "$tmp/$f"; done

flutter create . --org dev.learn --project-name tubelearn --platforms=android,ios

for f in "${KEEP[@]}"; do cp "$tmp/$f" "$f"; done
rm -rf "$tmp"

# media_kit_libs_ios_video needs iOS >= 13 (keep Xcode project in sync with the Podfile)
if [ -f ios/Runner.xcodeproj/project.pbxproj ]; then
  sed -i.bak 's/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]*;/IPHONEOS_DEPLOYMENT_TARGET = 13.0;/g' ios/Runner.xcodeproj/project.pbxproj
  rm -f ios/Runner.xcodeproj/project.pbxproj.bak
fi

# permission_handler_android >= 14.2 requires compileSdk 37
if [ -f android/app/build.gradle.kts ]; then
  sed -i.bak 's/compileSdk = flutter.compileSdkVersion/compileSdk = 37/g' android/app/build.gradle.kts
  rm -f android/app/build.gradle.kts.bak
fi

echo "Bootstrap complete."
