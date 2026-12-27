#!/bin/zsh

set -euo pipefail

SCRIPT_DIR=${0:A:h}
REPO_ROOT=${SCRIPT_DIR:h}
ANDROID_PROJECT_DIR="${SCRIPT_DIR}/android"
MANIFEST="${ANDROID_PROJECT_DIR}/AndroidManifest.xml"
JAVA_DIR="${ANDROID_PROJECT_DIR}/src/com/promptpanel/mobile"
APP_ID="com.promptpanel.mobile"
APK_PREFIX="PromptPanel"
OUTPUT_DIR=""
VARIANT="release"
PREVIEW_SUFFIX=""

ANDROID_SDK="${ANDROID_HOME:-${HOME}/Library/Android/sdk}"
BUILD_TOOLS="${ANDROID_SDK}/build-tools/34.0.0"
PLATFORM_JAR="${ANDROID_SDK}/platforms/android-34/android.jar"

export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home}"
export PATH="${JAVA_HOME}/bin:${BUILD_TOOLS}:${PATH}"

EPHEMERAL_KEYSTORE="false"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --output-dir)
            [[ -n "${2:-}" && "$2" != --* ]] || { echo "--output-dir requires a directory" >&2; exit 64; }
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --preview)
            VARIANT="preview"
            shift
            ;;
        --preview-suffix)
            [[ "${2:-}" =~ '^[a-z][a-z0-9]{0,31}$' ]] || {
                echo "--preview-suffix expects a lowercase identifier (e.g. density)" >&2
                exit 64
            }
            # A suffix always implies preview, even if --preview was omitted.
            VARIANT="preview"
            PREVIEW_SUFFIX="$2"
            shift 2
            ;;
        --ephemeral-keystore)
            EPHEMERAL_KEYSTORE="true"
            shift
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 64
            ;;
    esac
done

if [[ "$EPHEMERAL_KEYSTORE" == "true" || "$VARIANT" == "preview" ]]; then
    # Explicit verification builds never inherit a release signer.
    unset ANDROID_KEYSTORE_PATH ANDROID_KEY_PASS ANDROID_KEY_ALIAS
    EPHEMERAL_KEYSTORE="true"
fi
if [[ "$VARIANT" == "preview" ]]; then
    APP_ID="com.promptpanel.studio${PREVIEW_SUFFIX:+.$PREVIEW_SUFFIX}"
    APK_PREFIX="PromptPanel-studio${PREVIEW_SUFFIX:+-$PREVIEW_SUFFIX}"
    OUTPUT_DIR="${OUTPUT_DIR:-${REPO_ROOT}/dist/android-preview}"
elif [[ "$EPHEMERAL_KEYSTORE" == "true" ]]; then
    VARIANT="verification"
    OUTPUT_DIR="${OUTPUT_DIR:-${REPO_ROOT}/dist/android-verification}"
else
    OUTPUT_DIR="${OUTPUT_DIR:-${REPO_ROOT}/dist/release}"
fi
PACKAGE_PATH="${APP_ID//.//}"

# Android and macOS can ship independently. The updater also reads this pair from the APK name.
VERSION_PAIR="$(python3 - "$MANIFEST" <<'PY'
import re
import sys
import xml.etree.ElementTree as ET

root = ET.parse(sys.argv[1]).getroot()
ns = "{http://schemas.android.com/apk/res/android}"
version = root.get(ns + "versionName", "")
build = root.get(ns + "versionCode", "")
if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
    sys.exit("Expected a numeric x.y.z versionName in AndroidManifest.xml")
if not re.fullmatch(r"[1-9][0-9]{0,9}", build) or int(build) > 2100000000:
    sys.exit("Expected versionCode in 1..2100000000 in AndroidManifest.xml")
print(f"{version}+{build}")
PY
)"
SHORT_VERSION="${VERSION_PAIR%+*}"
BUILD_VERSION="${VERSION_PAIR##*+}"

[[ -f "$PLATFORM_JAR" ]] || { echo "Android platform jar not found: $PLATFORM_JAR" >&2; exit 1; }
[[ -x "${BUILD_TOOLS}/aapt2" ]] || { echo "aapt2 not found in $BUILD_TOOLS" >&2; exit 1; }
[[ -x "${BUILD_TOOLS}/d8" ]] || { echo "d8 not found in $BUILD_TOOLS" >&2; exit 1; }
[[ -x "${BUILD_TOOLS}/zipalign" ]] || { echo "zipalign not found in $BUILD_TOOLS" >&2; exit 1; }
[[ -x "${BUILD_TOOLS}/apksigner" ]] || { echo "apksigner not found in $BUILD_TOOLS" >&2; exit 1; }

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/promptpanel-android-build.XXXXXX")"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

RES_DIR="${WORK_DIR}/res"
GEN_DIR="${WORK_DIR}/gen"
CLASSES_DIR="${WORK_DIR}/classes"
DEX_DIR="${WORK_DIR}/dex"
mkdir -p "$RES_DIR" "$GEN_DIR" "$CLASSES_DIR" "$DEX_DIR" "$OUTPUT_DIR"

if [[ "$VARIANT" == "preview" ]]; then
    echo "[android-build] Staging 快贴·体验 ($APP_ID) with a single-use signing key..."
    # Both the manifest and Java provider use a literal authority. Keep them in
    # sync in the temporary source tree without touching the production files.
    python3 - "$MANIFEST" "$JAVA_DIR" "$WORK_DIR" "$APP_ID" "${ANDROID_PREVIEW_LABEL:-快贴·体验}" <<'PY'
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

manifest, source, work = map(Path, sys.argv[1:4])
app_id = sys.argv[4]
android = "http://schemas.android.com/apk/res/android"
ET.register_namespace("android", android)
tree = ET.parse(manifest)
root = tree.getroot()
original_id = root.get("package")
if original_id != "com.promptpanel.mobile":
    raise SystemExit("Unexpected production package in AndroidManifest.xml")
root.set("package", app_id)
app = root.find("application")
app.set(f"{{{android}}}label", sys.argv[5])
for component in app:
    name = component.get(f"{{{android}}}name", "")
    if name.startswith(original_id + "."):
        component.set(f"{{{android}}}name", name.replace(original_id, app_id, 1))
authority = app_id + ".apkprovider"
app.find("provider").set(f"{{{android}}}authorities", authority)
tree.write(work / "AndroidManifest.xml", encoding="utf-8", xml_declaration=True)

staged = work / "src"
staged.mkdir()
for java in source.glob("*.java"):
    text = java.read_text(encoding="utf-8").replace(original_id, app_id)
    (staged / java.name).write_text(text, encoding="utf-8")
if authority not in (staged / "UpdateApkProvider.java").read_text(encoding="utf-8"):
    raise SystemExit("Preview APK provider does not match manifest authority")
PY
    MANIFEST="${WORK_DIR}/AndroidManifest.xml"
    JAVA_DIR="${WORK_DIR}/src"
fi

echo "[android-build] Generating multi-density & Adaptive Icon resources (mdpi ~ xxxhdpi + anydpi-v26)..."
python3 - "$RES_DIR" "${REPO_ROOT}/Sources/PromptPanel/Resources/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png" <<'PY'
import sys
from pathlib import Path
from PIL import Image, ImageDraw

res_dir = Path(sys.argv[1])
master_icon_path = Path(sys.argv[2])
master = Image.open(master_icon_path).convert("RGBA")

# 1. Generate legacy & round mipmap PNGs across all Android screen densities
densities = {
    "mipmap-mdpi": 48,
    "mipmap-hdpi": 72,
    "mipmap-xhdpi": 96,
    "mipmap-xxhdpi": 144,
    "mipmap-xxxhdpi": 192,
}

for folder, px in densities.items():
    d_dir = res_dir / folder
    d_dir.mkdir(parents=True, exist_ok=True)
    resized = master.resize((px, px), Image.LANCZOS)
    resized.save(d_dir / "ic_launcher.png", "PNG")

    # Circular mask for roundIcon
    mask = Image.new("L", (px * 4, px * 4), 0)
    md = ImageDraw.Draw(mask)
    pad = int(px * 4 * 0.04)
    md.ellipse((pad, pad, px * 4 - pad - 1, px * 4 - pad - 1), fill=255)
    mask = mask.resize((px, px), Image.LANCZOS)
    round_img = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    round_img.paste(resized, (0, 0), mask)
    round_img.save(d_dir / "ic_launcher_round.png", "PNG")

# 2. Generate Adaptive Icon foreground & background (108dp per density)
fg_densities = {
    "drawable-mdpi": 108,
    "drawable-hdpi": 162,
    "drawable-xhdpi": 216,
    "drawable-xxhdpi": 324,
    "drawable-xxxhdpi": 432,
}

# Render high-res 1024x1024 foreground (cards inside safe 66/108 inner zone) and background
W = 1024
bg = Image.new("RGBA", (W, W), (0, 0, 0, 255))
top, bottom = (34, 37, 48), (13, 14, 18)
grad = Image.new("RGBA", (1, W), 0)
for y in range(W):
    t = y / (W - 1)
    e = 1 - (1 - t) ** 2
    r = int(top[0] * (1 - e) + bottom[0] * e)
    g = int(top[1] * (1 - e) + bottom[1] * e)
    b = int(top[2] * (1 - e) + bottom[2] * e)
    grad.putpixel((0, y), (r, g, b, 255))
bg = grad.resize((W, W))

fg = Image.new("RGBA", (W, W), (0, 0, 0, 0))
cx, cy = W // 2, W // 2
card_w = int(W * 0.42)
card_h = int(W * 0.072)
gap = int(W * 0.036)
radius = int(card_h * 0.44)

top_y = cy - card_h - gap - card_h // 2
mid_y = cy - card_h // 2
bot_y = cy + gap + card_h // 2

panel_pad = int(W * 0.042)
panel_box = (
    cx - card_w // 2 - panel_pad,
    top_y - card_h // 2 - panel_pad,
    cx + card_w // 2 + panel_pad,
    bot_y + card_h // 2 + panel_pad,
)
pd = ImageDraw.Draw(fg)
pd.rounded_rectangle(panel_box, radius=int(W * 0.03), fill=(255, 255, 255, 16), outline=(255, 255, 255, 38), width=3)

cards = [
    (top_y, int(card_w * 1.00), (236, 238, 246, 255), True),
    (mid_y, int(card_w * 0.86), (186, 192, 210, 255), False),
    (bot_y, int(card_w * 0.70), (138, 145, 166, 255), False),
]
for y, w, color, selected in cards:
    x0, x1 = cx - w // 2, cx + w // 2
    y0, y1 = y - card_h // 2, y + card_h // 2
    pd.rounded_rectangle((x0, y0, x1, y1), radius=radius, fill=color)
    if selected:
        sw = int(card_h * 0.22)
        sp = int(card_h * 0.18)
        pd.rounded_rectangle((x0 + sp, y0 + sp, x0 + sp + sw, y1 - sp), radius=sw // 2, fill=(124, 140, 248, 255))
        dr = int(card_h * 0.10)
        dcx = x1 - int(card_h * 0.55)
        pd.ellipse((dcx - dr, y - dr, dcx + dr, y + dr), fill=(124, 140, 248, 110))

for folder, px in fg_densities.items():
    d_dir = res_dir / folder
    d_dir.mkdir(parents=True, exist_ok=True)
    bg.resize((px, px), Image.LANCZOS).save(d_dir / "ic_launcher_background.png", "PNG")
    fg.resize((px, px), Image.LANCZOS).save(d_dir / "ic_launcher_foreground.png", "PNG")

# 3. Write mipmap-anydpi-v26 adaptive-icon XMLs
anydpi = res_dir / "mipmap-anydpi-v26"
anydpi.mkdir(parents=True, exist_ok=True)
adaptive_xml = """<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background" />
    <foreground android:drawable="@drawable/ic_launcher_foreground" />
</adaptive-icon>
"""
(anydpi / "ic_launcher.xml").write_text(adaptive_xml, encoding="utf-8")
(anydpi / "ic_launcher_round.xml").write_text(adaptive_xml, encoding="utf-8")

# 4. Write Android Network Security Config (HTTPS required globally; cleartext permitted strictly for local loopback debugging)
xml_dir = res_dir / "xml"
xml_dir.mkdir(parents=True, exist_ok=True)
network_security_xml = """<?xml version="1.0" encoding="utf-8"?>
<network-security-config>
    <base-config cleartextTrafficPermitted="false" />
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">localhost</domain>
        <domain includeSubdomains="false">127.0.0.1</domain>
        <domain includeSubdomains="false">10.0.2.2</domain>
    </domain-config>
</network-security-config>
"""
(xml_dir / "network_security_config.xml").write_text(network_security_xml, encoding="utf-8")

apk_paths_xml = """<?xml version="1.0" encoding="utf-8"?>
<paths xmlns:android="http://schemas.android.com/apk/res/android">
    <files-path name="updates" path="updates/" />
</paths>
"""
(xml_dir / "apk_provider_paths.xml").write_text(apk_paths_xml, encoding="utf-8")
PY

echo "[android-build] Compiling resources with aapt2..."
"${BUILD_TOOLS}/aapt2" compile --dir "$RES_DIR" -o "${WORK_DIR}/compiled_res.zip"

echo "[android-build] Linking APK resources and assets..."
"${BUILD_TOOLS}/aapt2" link \
    -I "$PLATFORM_JAR" \
    --manifest "$MANIFEST" \
    -A "${ANDROID_PROJECT_DIR}/assets" \
    --java "$GEN_DIR" \
    -o "${WORK_DIR}/unaligned.apk" \
    "${WORK_DIR}/compiled_res.zip"

echo "[android-build] Compiling Java sources..."
# Build Tools 34 needs parameter names on the synthetic ValueCallback bridge emitted by JDK 21.
javac -parameters -source 1.8 -target 1.8 \
    -bootclasspath "$PLATFORM_JAR" \
    -encoding UTF-8 \
    -d "$CLASSES_DIR" \
    "${GEN_DIR}/${PACKAGE_PATH}/R.java" \
    "${JAVA_DIR}/"*.java

echo "[android-build] Converting bytecode to DEX (all-ABI universal bytecode)..."
CLASS_FILES=("${CLASSES_DIR}/${PACKAGE_PATH}/"*.class)
"${BUILD_TOOLS}/d8" \
    --release \
    --min-api 21 \
    --lib "$PLATFORM_JAR" \
    --output "$DEX_DIR" \
    "${CLASS_FILES[@]}"

(
    cd "$DEX_DIR"
    zip -q "${WORK_DIR}/unaligned.apk" classes.dex
)

echo "[android-build] Running zipalign (4-byte & page alignment)..."
"${BUILD_TOOLS}/zipalign" -p -f 4 "${WORK_DIR}/unaligned.apk" "${WORK_DIR}/aligned.apk"
"${BUILD_TOOLS}/zipalign" -c 4 "${WORK_DIR}/aligned.apk"

KEY_ALIAS="${ANDROID_KEY_ALIAS:-promptpanel}"
if [[ -n "${ANDROID_KEYSTORE_PATH:-}" ]]; then
    KEYSTORE_PATH="$ANDROID_KEYSTORE_PATH"
    if [[ ! -f "$KEYSTORE_PATH" ]]; then
        echo "Configured ANDROID_KEYSTORE_PATH does not exist: $KEYSTORE_PATH" >&2
        exit 1
    fi
    if [[ -z "${ANDROID_KEY_PASS:-}" ]]; then
        echo "ANDROID_KEY_PASS must be provided when ANDROID_KEYSTORE_PATH is set." >&2
        exit 1
    fi
    KEY_PASS="$ANDROID_KEY_PASS"
elif [[ "${CI:-}" == "true" || "$EPHEMERAL_KEYSTORE" == "true" ]]; then
    KEYSTORE_PATH="${WORK_DIR}/ephemeral-dev.p12"
    KEY_PASS="$(openssl rand -hex 24)"
    echo "[android-build] Generating ephemeral local keystore for verification build..."
    KEY_PASS="$KEY_PASS" keytool -genkeypair \
        -v \
        -keystore "$KEYSTORE_PATH" \
        -storetype PKCS12 \
        -alias "$KEY_ALIAS" \
        -keyalg RSA \
        -keysize 2048 \
        -sigalg SHA256withRSA \
        -validity 365 \
        -storepass:env KEY_PASS \
        -keypass:env KEY_PASS \
        -dname "CN=PromptPanel Dev Build, OU=Mobile, O=qilaidev, C=CN" >/dev/null 2>&1
else
    SIGNING_DIR="${HOME}/.config/promptpanel/android-signing"
    KEYSTORE_PATH="${SIGNING_DIR}/promptpanel-release.p12"
    KEYPASS_FILE="${SIGNING_DIR}/keystore.pass"
    if [[ -f "$KEYSTORE_PATH" && -f "$KEYPASS_FILE" ]]; then
        KEY_PASS="$(<"$KEYPASS_FILE")"
        echo "[android-build] Reusing persistent local release keystore."
    elif [[ -e "$KEYSTORE_PATH" || -L "$KEYSTORE_PATH" || -e "$KEYPASS_FILE" || -L "$KEYPASS_FILE" ]]; then
        echo "Incomplete Android signing pair. Restore the matching keystore and password before building." >&2
        exit 1
    else
        mkdir -p "$SIGNING_DIR"
        chmod 700 "$SIGNING_DIR"
        KEY_PASS="$(openssl rand -hex 24)"
        umask 077
        (setopt noclobber; printf '%s' "$KEY_PASS" > "$KEYPASS_FILE")
        chmod 600 "$KEYPASS_FILE"
        echo "[android-build] Creating persistent local release keystore at ${KEYSTORE_PATH}..."
        KEY_PASS="$KEY_PASS" keytool -genkeypair \
            -v \
            -keystore "$KEYSTORE_PATH" \
            -storetype PKCS12 \
            -alias "$KEY_ALIAS" \
            -keyalg RSA \
            -keysize 2048 \
            -sigalg SHA256withRSA \
            -validity 10950 \
            -storepass:env KEY_PASS \
            -keypass:env KEY_PASS \
            -dname "CN=PromptPanel Local Release, OU=Mobile, O=qilaidev, C=CN" >/dev/null 2>&1
        chmod 600 "$KEYSTORE_PATH"
    fi
fi

FINAL_APK="${OUTPUT_DIR}/${APK_PREFIX}-${SHORT_VERSION}+${BUILD_VERSION}-android.apk"
echo "[android-build] Signing APK with V1 + V2 + V3 signature schemes..."
KEY_PASS="$KEY_PASS" "${BUILD_TOOLS}/apksigner" sign \
    --ks "$KEYSTORE_PATH" \
    --ks-key-alias "$KEY_ALIAS" \
    --ks-pass env:KEY_PASS \
    --key-pass env:KEY_PASS \
    --v1-signing-enabled true \
    --v2-signing-enabled true \
    --v3-signing-enabled true \
    --out "$FINAL_APK" \
    "${WORK_DIR}/aligned.apk"

echo "[android-build] Verifying APK signature schemes..."
"${BUILD_TOOLS}/apksigner" verify --verbose --print-certs "$FINAL_APK"

echo "[android-build] Signed ${VARIANT} APK ready: ${FINAL_APK}"
