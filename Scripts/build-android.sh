#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/.build/android"
export JAVA_HOME="${JAVA_HOME:-$PWD/.build/tooling/java/Contents/Home}"
export PATH="$JAVA_HOME/bin:$PATH"
if [[ -n "${ANDROID_HOME:-}" ]]; then
  tools="$ANDROID_HOME/build-tools/35.0.0"
  android="$ANDROID_HOME/platforms/android-35/android.jar"
else
  tools="$PWD/.build/tooling/build-tools/android-15"
  android="$PWD/.build/tooling/platform/android-35/android.jar"
fi
mkdir -p "$out/classes"
"$tools/aapt2" compile --dir Android/res -o "$out/res.zip"
"$tools/aapt2" link -I "$android" --manifest Android/AndroidManifest.xml -A Client -o "$out/unsigned.apk" "$out/res.zip"
javac --release 8 -encoding UTF-8 -classpath "$android" -d "$out/classes" Android/*.java
"$tools/d8" --min-api 28 --lib "$android" --output "$out" "$out"/classes/org/daisyjournal/daisy/*.class
(cd "$out" && zip -q unsigned.apk classes.dex)
"$tools/zipalign" -f 4 "$out/unsigned.apk" "$out/aligned.apk"
if [[ -n "${DAISY_KEYSTORE:-}" ]]; then
  "$tools/apksigner" sign --ks "$DAISY_KEYSTORE" --out "$out/daisy.apk" "$out/aligned.apk"
else
  key="$out/test.jks"
  if [[ ! -e "$key" ]]; then
    keytool -genkeypair -keystore "$key" -storepass android -keypass android -alias debug -keyalg RSA -keysize 2048 -validity 3650 -dname "CN=daisy local testing"
  fi
  "$tools/apksigner" sign --ks "$key" --ks-pass pass:android --out "$out/daisy.apk" "$out/aligned.apk"
fi
"$tools/apksigner" verify --verbose "$out/daisy.apk"
