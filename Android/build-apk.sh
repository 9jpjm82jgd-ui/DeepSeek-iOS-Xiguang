#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK}"
tools="$sdk/build-tools/35.0.0"
platform="$sdk/platforms/android-35/android.jar"
build="$(mktemp -d)"
trap 'rm -rf "$build"' EXIT

mkdir -p "$build/res/mipmap-xxxhdpi" "$build/classes" "$build/dex" ../dist
cp -R res/values "$build/res/"
cp ../App/Assets.xcassets/AppIcon.appiconset/Icon.png "$build/res/mipmap-xxxhdpi/ic_launcher.png"
"$tools/aapt2" compile --dir "$build/res" -o "$build/resources.zip"
"$tools/aapt2" link -I "$platform" --manifest AndroidManifest.xml \
  -o "$build/resources.apk" "$build/resources.zip"
find src -name '*.java' > "$build/sources.txt"
javac -encoding UTF-8 --release 8 -classpath "$platform" -d "$build/classes" @"$build/sources.txt"
jar cf "$build/classes.jar" -C "$build/classes" .
"$tools/d8" --release --min-api 26 --lib "$platform" --output "$build/dex" "$build/classes.jar"
(cd "$build/dex" && zip -q "$build/resources.apk" classes.dex)
"$tools/zipalign" -f 4 "$build/resources.apk" ../dist/Xiguang-android-unsigned.apk
"$tools/zipalign" -c 4 ../dist/Xiguang-android-unsigned.apk
"$tools/aapt2" dump badging ../dist/Xiguang-android-unsigned.apk
cp "$tools/lib/apksigner.jar" ../dist/
