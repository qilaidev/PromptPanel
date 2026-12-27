#!/bin/zsh
# Run on an explicitly selected emulator only. This package never shares the production app's UID.
set -euo pipefail
ROOT=${0:A:h:h:h}
SDK="${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK}"
TOOLS="$SDK/build-tools/34.0.0"
PLATFORM="$SDK/platforms/android-34/android.jar"
[[ -z "${JAVA_HOME:-}" ]] || export PATH="$JAVA_HOME/bin:$PATH"
SERIAL="${1:-}"
[[ "$SERIAL" =~ '^emulator-[0-9]+$' ]] || { echo "Pass the emulator serial as the first argument" >&2; exit 64; }
device() { adb -s "$SERIAL" "$@"; }
[[ "$(device shell getprop ro.kernel.qemu | tr -d '\r')" == 1 ]] || exit 1

WORK=$(mktemp -d "${TMPDIR:-/tmp}/pp-storage.XXXXXXXX")
APP="com.promptpanel.storagetest.t$(openssl rand -hex 8)"
INSTALLED=0
cleanup() {
    if (( INSTALLED )); then device uninstall "$APP" >/dev/null; fi
    rm -rf -- "$WORK"
}
trap cleanup EXIT
mkdir -p "$WORK/classes" "$WORK/dex"
cat > "$WORK/AndroidManifest.xml" <<EOF
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="$APP">
    <uses-sdk android:minSdkVersion="21" android:targetSdkVersion="34"/>
    <application android:allowBackup="false"/>
    <instrumentation android:name="com.promptpanel.mobile.StorageTestRunner" android:targetPackage="$APP"/>
</manifest>
EOF
"$TOOLS/aapt2" link -I "$PLATFORM" --manifest "$WORK/AndroidManifest.xml" -o "$WORK/tests.apk"
SRC="$ROOT/mobile/android/src/com/promptpanel/mobile"
javac -source 8 -target 8 -bootclasspath "$PLATFORM" -encoding UTF-8 -d "$WORK/classes" \
    "$SRC/LocalCipher.java" "$SRC/SecureStorage.java" "$ROOT/mobile/tests/StorageTestRunner.java"
"$TOOLS/d8" --min-api 21 --lib "$PLATFORM" --output "$WORK/dex" "$WORK"/classes/com/promptpanel/mobile/*.class
(cd "$WORK/dex" && zip -q "$WORK/tests.apk" classes.dex)
export PP_TEST_PASSWORD="$(openssl rand -hex 24)"
keytool -genkeypair -alias tests -keystore "$WORK/test.p12" -keyalg RSA -keysize 2048 -validity 1 \
    -storepass:env PP_TEST_PASSWORD -keypass:env PP_TEST_PASSWORD -dname 'CN=Storage Tests' >/dev/null 2>&1
"$TOOLS/apksigner" sign --ks "$WORK/test.p12" --ks-pass env:PP_TEST_PASSWORD "$WORK/tests.apk"
unset PP_TEST_PASSWORD
device install --no-incremental "$WORK/tests.apk"
INSTALLED=1
for phase in migrate restart; do
    device shell am force-stop "$APP"
    result="$(device shell am instrument -r -w -e phase "$phase" "$APP/com.promptpanel.mobile.StorageTestRunner" | tr -d '\r')"
    print -r -- "$result"
    [[ "$result" == *"PASS $phase "* && "$result" == *"INSTRUMENTATION_CODE: -1"* ]] || exit 1
done
