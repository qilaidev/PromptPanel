#!/bin/zsh
# Isolated WebView test. Never installs over an existing package, never uses the release signer.
set -euo pipefail
ROOT=${0:A:h:h:h}
SERIAL="${1:-}"
[[ "$SERIAL" =~ '^emulator-[0-9]+$' ]] || { echo 'Expected emulator serial' >&2; exit 64; }
device() { adb -s "$SERIAL" "$@"; }
[[ "$(device shell getprop ro.kernel.qemu | tr -d '\r')" == 1 ]] || exit 1
WORK=$(mktemp -d "${TMPDIR:-/tmp}/pp-ui.XXXXXXXX")
SUFFIX="test$(openssl rand -hex 8)"
APP="com.promptpanel.studio.$SUFFIX"
INSTALLED=0
cleanup() {
    if (( INSTALLED )); then device uninstall "$APP" >/dev/null; fi
    rm -rf -- "$WORK"
}
trap cleanup EXIT
mkdir -p "$WORK/mobile/android"
cp -R "$ROOT/mobile/android/src" "$ROOT/mobile/android/assets" "$WORK/mobile/android/"
cp "$ROOT/mobile/tests/MobileUITestRunner.java" "$WORK/mobile/android/src/com/promptpanel/mobile/"
cp "$ROOT/mobile/build-android.sh" "$WORK/mobile/"
ln -s "$ROOT/Sources" "$WORK/Sources"
sed "s|</manifest>|<instrumentation android:name=\"$APP.MobileUITestRunner\" android:targetPackage=\"$APP\"/></manifest>|" \
    "$ROOT/mobile/android/AndroidManifest.xml" >"$WORK/mobile/android/AndroidManifest.xml"
"$WORK/mobile/build-android.sh" --preview-suffix "$SUFFIX" --output-dir "$WORK/out"
device install --no-incremental "$WORK"/out/*.apk
INSTALLED=1
phases="${PP_UI_PHASES:-performance interactions recover}"
port="${PP_UI_LOCAL_PORT:-0}"
[[ "$port" =~ '^[0-9]{1,5}$' ]] && (( port <= 65535 )) || exit 64
run_id=$(openssl rand -hex 16)
if [[ "$phases" == "crossDevice" ]]; then
    mac_port="${PP_UI_MAC_PORT:-0}"
    [[ "$mac_port" =~ '^[0-9]{1,5}$' ]] && (( mac_port > 0 && mac_port <= 65535 && port > 0 )) || exit 64
    device reverse --list | tr -d '\r' | grep -Eq " tcp:$port tcp:$mac_port$" || exit 64
    phases="pairStart pairBody pairTitle pairVerify"
    plugin="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
    swift_args=(--package-path "$ROOT" --jobs 2 --enable-swift-testing --disable-xctest
        -Xswiftc -DPROMPTPANEL_SWIFT_TESTING -Xswiftc -DPROMPTPANEL_ANDROID_INTEROP --filter androidPeer)
    if [[ -d "$plugin" ]]; then swift_args+=(-Xswiftc -plugin-path -Xswiftc "$plugin"); fi
fi
for phase in ${=phases}; do
    case "$phase" in
        performance|interactions|recover|touch|composition|decisions|sync|volume|reload|verifyVolume|stage|resumeStaged|partial) ;;
        pairStart|pairBody|pairTitle|pairVerify) [[ -n "${mac_port:-}" ]] || exit 64 ;;
        *) echo 'Unknown UI test phase' >&2; exit 64 ;;
    esac
    device shell am force-stop "$APP"
    result="$(device shell am instrument -r -w -e phase "$phase" -e loopbackPort "$port" -e runID "$run_id" "$APP/.MobileUITestRunner" | tr -d '\r')"
    print -r -- "$result"
    [[ "$result" == *"PASS $phase"* && "$result" == *"INSTRUMENTATION_CODE: -1"* ]] || exit 1
    if [[ "$phase" == pair* && "$phase" != pairVerify ]]; then
        PP_PEER_STEP="$phase" PP_PEER_RUN="$run_id" PP_PEER_PORT="$mac_port" \
            swift test "${swift_args[@]}" | tee "$WORK/peer.log"
        grep -q "PASS Mac $phase" "$WORK/peer.log"
        if [[ "$phase" == pairStart ]]; then swift_args+=(--skip-build); fi
    fi
done
