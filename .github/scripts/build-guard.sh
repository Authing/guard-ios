#!/bin/bash
set -euo pipefail

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

if [[ $# -lt 2 || $# -gt 3 ]]; then
  fail "Usage: $0 <source-directory> <output-directory> [expected-version]"
fi

source_dir="$1"
output_dir="$2"
expected_version="${3:-}"
project="$source_dir/Guard/Guard.xcodeproj"
deployment_target='12.0'

[[ -d "$project" ]] || fail "Guard Xcode project missing at $project"
sw_vers
xcode_version="$(xcodebuild -version)"
printf '%s\n' "$xcode_version"
[[ "$xcode_version" == $'Xcode 16.4\nBuild version 16F6' ]] || fail 'Guard packaging requires Xcode 16.4 (16F6).'

for sdk in iphoneos iphonesimulator; do
  sdk_path="$(xcrun --sdk "$sdk" --show-sdk-path)"
  minimum="$(plutil -extract "SupportedTargets.$sdk.MinimumDeploymentTarget" raw "$sdk_path/SDKSettings.json")"
  printf '%s SDK minimum deployment target: %s\n' "$sdk" "$minimum"
  [[ "$minimum" == "$deployment_target" ]] || fail "Unexpected minimum deployment target for $sdk: $minimum"
done

version="$(xcodebuild -project "$project" -configuration Release -target Guard -sdk iphoneos -showBuildSettings -json \
  | plutil -extract 0.buildSettings.MARKETING_VERSION raw -o - -)"
[[ -n "$version" ]] || fail 'The Guard target must define MARKETING_VERSION.'
if [[ -n "$expected_version" && "$expected_version" != "$version" ]]; then
  fail "Expected Guard version $expected_version, but the project specifies $version."
fi
printf 'Building Guard %s for iOS %s\n' "$version" "$deployment_target"

work_dir="$(mktemp -d "${TMPDIR:-/tmp}/guard-build.XXXXXXXX")"
trap 'rm -rf "$work_dir"' EXIT

build_framework() {
  local sdk="$1" variant="$2" architectures="$3"
  xcodebuild -project "$project" -configuration Release -target Guard -sdk "$sdk" \
    ONLY_ACTIVE_ARCH=NO "ARCHS=$architectures" CODE_SIGNING_ALLOWED=NO \
    BUILD_LIBRARY_FOR_DISTRIBUTION=YES "IPHONEOS_DEPLOYMENT_TARGET=$deployment_target" \
    CONFIGURATION_BUILD_DIR="$work_dir/$variant" OBJROOT="$work_dir/$variant-objects"
}

build_framework iphoneos device arm64
build_framework iphonesimulator simulator 'arm64 x86_64'

xcframework="$work_dir/Guard.xcframework"
xcodebuild -create-xcframework -framework "$work_dir/device/Guard.framework" \
  -framework "$work_dir/simulator/Guard.framework" -output "$xcframework"

verify_framework() {
  local framework="$1" platform="$2"
  shift 2
  local plist="$framework/Info.plist" binary="$framework/Guard"
  local bundle_version bundle_target architecture build_info architecture_list minimum
  local -a actual_architectures

  bundle_version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")"
  bundle_target="$(/usr/libexec/PlistBuddy -c 'Print MinimumOSVersion' "$plist")"
  [[ "$bundle_version" == "$version" ]] || fail "$platform framework version is $bundle_version, expected $version."
  [[ "$bundle_target" == "$deployment_target" ]] || fail "$platform Info.plist deployment target is $bundle_target, expected $deployment_target."

  architecture_list="$(xcrun lipo "$binary" -archs)"
  read -r -a actual_architectures <<< "$architecture_list"
  [[ "${#actual_architectures[@]}" -eq "$#" ]] || fail "$platform framework has unexpected architectures: $architecture_list"

  for architecture in "$@"; do
    xcrun lipo "$binary" -verify_arch "$architecture"
    minimum="$deployment_target"
    # The Apple silicon simulator linker uses iOS 14.0 as its arm64 minimum.
    if [[ "$platform" == 'IOSSIMULATOR' && "$architecture" == 'arm64' ]]; then
      minimum='14.0'
    fi
    build_info="$(xcrun vtool -arch "$architecture" -show-build "$binary")"
    printf '%s\n' "$build_info"
    if ! awk -v platform="$platform" -v minimum="$minimum" '
      $1 == "platform" && $2 == platform { platform_ok = 1 }
      $1 == "minos" && $2 == minimum { minimum_ok = 1 }
      END { exit !(platform_ok && minimum_ok) }
    ' <<< "$build_info"; then
      fail "$platform $architecture Mach-O must target iOS $minimum."
    fi
  done
}

verify_framework "$xcframework/ios-arm64/Guard.framework" IOS arm64
verify_framework "$xcframework/ios-arm64_x86_64-simulator/Guard.framework" IOSSIMULATOR arm64 x86_64

(
  cd "$work_dir"
  zip -qr -X Guard.xcframework.zip Guard.xcframework
  unzip -tq Guard.xcframework.zip
  shasum -a 256 Guard.xcframework.zip > Guard.xcframework.zip.sha256
)

mkdir -p "$output_dir"
cp "$work_dir/Guard.xcframework.zip" "$work_dir/Guard.xcframework.zip.sha256" "$output_dir/"
(cd "$output_dir" && shasum -a 256 -c Guard.xcframework.zip.sha256)
