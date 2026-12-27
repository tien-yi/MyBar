#!/bin/sh
set -e
cd "$(dirname "$0")"
mkdir -p MyBar.app/Contents/MacOS MyBar.app/Contents/Resources
cp -R en.lproj zh-Hant.lproj MyBar.app/Contents/Resources/
cp Info.plist MyBar.app/Contents/Info.plist
swiftc -O -swift-version 5 -target arm64-apple-macosx14.2 -import-objc-header Private.h main.swift -o MyBar.app/Contents/MacOS/MyBar
codesign --force --sign - MyBar.app
