#!/usr/bin/env bash
# 在本机钥匙串内签名，只有公钥进入应用。
set -euo pipefail
cd "$(dirname "$0")/.."
tools=.build/artifacts/sparkle/Sparkle/bin
account=cn.xieyuqiyu.devdock
out=dist/universal
plist="$out/DevDock.app/Contents/Info.plist"
archive=DevDock-macOS-universal.zip
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
key=$("$tools/generate_keys" --account "$account" -p)
if [[ "$key" != "$(plutil -extract SUPublicEDKey raw "$plist")" ]]; then
  echo "钥匙串和 DevDock 内置的更新公钥不匹配" >&2
  exit 1
fi
stage=$(mktemp -d "$out/.sign.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
cp "$out/$archive" "$stage/"
# 只签发与当前构建完全一致的归档，避免复用旧 ZIP。
ditto -x -k "$stage/$archive" "$stage/check"
git diff --no-index --quiet -- "$out/DevDock.app" "$stage/check/DevDock.app"
codesign --verify --deep --strict --all-architectures "$stage/check/DevDock.app"
rm -rf "$stage/check"
url="https://github.com/xieyuqiyu-source/DevDock/releases/download/v$version/"
"$tools/generate_appcast" --account "$account" --download-url-prefix "$url" "$stage"
feed="$stage/appcast.xml"
"$tools/sign_update" --account "$account" --verify "$feed"
signature=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' "$feed")
[[ -n "$signature" ]]
"$tools/sign_update" --account "$account" --verify "$stage/$archive" "$signature"
[[ "$(xmllint --xpath 'string(/rss/channel/item/enclosure/@url)' "$feed")" == "$url$archive" ]]
[[ "$(xmllint --xpath 'string(/rss/channel/item/*[local-name()="version"])' "$feed")" == "$(plutil -extract CFBundleVersion raw "$plist")" ]]
mv "$feed" "$out/appcast.xml"
echo "签名校验通过。v$version 发布文件在 $out 下，包含 $archive 与 appcast.xml。"
