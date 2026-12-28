#!/bin/bash
# 番組の声（VOICEVOX Nemo）の部品を公式の配布元から取得する。XcodeGen の前に実行する。
# 規約: https://github.com/VOICEVOX/voicevox_vvm/blob/main/TERMS.txt  https://voicevox.hiroshiba.jp/nemo/term/
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=Vendor
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
rm -rf "$OUT"; mkdir -p "$OUT/voice"
get() { # url sha256 file
  curl -fsSL --retry 4 --retry-delay 3 -o "$TMP/$3" "$1"
  local actual; actual=$( (shasum -a 256 "$TMP/$3" 2>/dev/null || sha256sum "$TMP/$3") | cut -d' ' -f1)
  [ "$actual" = "$2" ] || { echo "checksum mismatch: $1" >&2; exit 1; }
}
get https://github.com/VOICEVOX/voicevox_core/releases/download/0.17.2/voicevox_core-xcframework-0.17.2.zip 82e035b4fe9567f5d94e4f245eec16624b561ff720c2c373fe82cf9a5c1b13bb core.zip
get https://github.com/VOICEVOX/onnxruntime-builder/releases/download/voicevox_onnxruntime-1.23.2/voicevox_onnxruntime-ios-xcframework-1.23.2.zip c9c33b2653125441d6a2475194ed7971a908687c0d99d8944337b0ca85ea646d ort.zip
get https://github.com/r9y9/open_jtalk/releases/download/v1.11.1/open_jtalk_dic_utf_8-1.11.tar.gz fe6ba0e43542cef98339abdffd903e062008ea170b04e7e2a35da805902f382a dic.tgz
get https://github.com/VOICEVOX/voicevox_vvm/releases/download/0.18.0/n0.vvm f9793559a0ecad1622c15e68674860d7d00ce2736cf02b3f46b083e989c74ec7 n0.vvm
unzip -q "$TMP/core.zip" -d "$OUT"; unzip -q "$TMP/ort.zip" -d "$OUT"
# Apple accepts only letters, digits, hyphens and periods in a bundle identifier.
find "$OUT/voicevox_onnxruntime.xcframework" -path '*.framework/Info.plist' | while read -r plist; do
  perl -0pi -e 's{(<key>CFBundleIdentifier</key>\s*<string>)([^<]*)}{my ($k,$v)=($1,$2); $v =~ tr/_/-/; $k.$v}e' "$plist"
done
if grep -rA1 --include=Info.plist CFBundleIdentifier "$OUT" | grep '<string>' | sed 's/.*<string>//' | grep -q _; then echo "invalid identifier remains" >&2; exit 1; fi
python3 tools/normalize_frameworks.py
tar xzf "$TMP/dic.tgz" -C "$OUT/voice"; mv "$TMP/n0.vvm" "$OUT/voice/"
ls "$OUT" "$OUT/voice"
