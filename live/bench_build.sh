#!/bin/zsh
# usage: ./bench_build.sh [git ref to compare with, default main]
# Builds everything a live run needs into build/bench/. Starts nothing, installs nothing.
#   before/JustType.app   the app at that ref        after/JustType.app   the app as it is here
#   TypeBench.app         the typing window (its own app id, because JustType ignores itself)
set -e
cd "$(dirname $0)"
LIVE=$PWD; OUT=$LIVE/build/bench; REF=${1:-main}
SIGN=$(security find-identity -p codesigning 2>/dev/null | awk '/JustType Local Signing/ {print $2; exit}')
[[ -n $SIGN ]] || { echo "No 'JustType Local Signing' identity: run install.sh once first"; exit 1; }

bundle() {   # app path, binary, bundle id, resources dir
  rm -rf $1; mkdir -p $1/Contents/MacOS $1/Contents/Resources
  cp $2 $1/Contents/MacOS/JustType
  cp $4/model.json $4/weights.bin $1/Contents/Resources/
  cat > $1/Contents/Info.plist <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$3</string>
<key>CFBundleName</key><string>${${1:t}%.app}</string>
<key>CFBundleExecutable</key><string>JustType</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PL
  codesign --force --sign $SIGN --identifier $3 $1
}

mkdir -p $OUT
swift build -c release --scratch-path $OUT/.after | tail -1
rm -rf $OUT/src; mkdir $OUT/src; git archive $REF . | tar -x -C $OUT/src
swift build -c release --package-path $OUT/src --scratch-path $OUT/.before | tail -1
bundle $OUT/after/JustType.app  $OUT/.after/release/JustType  local.justtype       $LIVE/Resources
bundle $OUT/before/JustType.app $OUT/.before/release/JustType local.justtype       $OUT/src/Resources
bundle $OUT/TypeBench.app       $OUT/.after/release/JustType  local.justtype.bench $LIVE/Resources
git rev-parse --short $REF > $OUT/before/ref
echo "ready in $OUT"
