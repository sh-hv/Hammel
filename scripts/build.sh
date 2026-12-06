#!/bin/bash

set -o pipefail
: > build.log

build() {
  xcodebuild -project Hammel.xcodeproj -scheme Hammel -configuration Release -sdk iphoneos \
    -destination 'generic/platform=iOS' -derivedDataPath build \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    "$@" build 2>&1 | tee -a build.log | tail -n 25
}

ok=0
if [ -d Icon/hamel.icon ] && ruby scripts/add_icon_composer.rb; then
  echo "== Build with Icon Composer icon =="
  if build ASSETCATALOG_COMPILER_APPICON_NAME=hamel; then ok=1; else
    echo "::warning::Build with the Icon Composer icon failed. Falling back to the PNG icon."
    rm -rf build Hammel.xcodeproj && xcodegen generate
  fi
else
  echo "::warning::Could not add the Icon Composer icon. Using the PNG icon."
fi

if [ "$ok" != 1 ]; then
  echo "== Build with PNG icon =="
  build ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon || exit 1
fi

APP=$(find build/Build/Products -maxdepth 3 -name "Hammel.app" | head -n 1)
[ -n "$APP" ] || { echo "Hammel.app not found"; exit 1; }
rm -rf Payload && mkdir Payload && cp -R "$APP" Payload/
rm -f Hammel.ipa && zip -qry Hammel.ipa Payload
ls -lh Hammel.ipa
