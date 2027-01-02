#!/bin/sh
set -e
cd "$(dirname "$0")"
mkdir -p MyBar.app/Contents/MacOS MyBar.app/Contents/Resources
cp -R en.lproj zh-Hant.lproj MyBar.app/Contents/Resources/
cp Info.plist MyBar.app/Contents/Info.plist
swiftc -O -swift-version 5 -target arm64-apple-macosx14.2 -import-objc-header Private.h main.swift -o MyBar.app/Contents/MacOS/MyBar
# With a certificate of its own, MyBar keeps its permissions after an update. Without one it is signed ad hoc.
identity="MyBar Local Signing"
security find-identity -p codesigning | grep -q "\"$identity\"" || identity=-
codesign --force --sign "$identity" MyBar.app
