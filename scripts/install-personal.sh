#!/bin/bash
# Build the personal Notch Release app without opening Xcode, sign it with a
# stable local certificate, and replace the copy in Applications.
# Xcode itself can stay closed. Command Line Tools alone are not enough.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

# These match boringNotch.xcodeproj. AXIsProcessTrusted() runs in the helper.
app_bundle_id="local.notch"
helper_bundle_id="local.notch.XPCHelper"
identity_name="Notch Personal Local"

login_item=0
reset_accessibility=0
for arg in "$@"; do
    case "$arg" in
        --login) login_item=1 ;;
        --reset-accessibility) reset_accessibility=1 ;;
        *)
            echo "Usage: ./scripts/install-personal.sh [--login] [--reset-accessibility]" >&2
            exit 1
            ;;
    esac
done

confirm_bundle_ids() {
    local pbx="$root/boringNotch.xcodeproj/project.pbxproj"
    if ! grep -F -q "PRODUCT_BUNDLE_IDENTIFIER = ${app_bundle_id};" "$pbx"; then
        echo "Expected app bundle id ${app_bundle_id} in $pbx" >&2
        exit 1
    fi
    if ! grep -F -q "PRODUCT_BUNDLE_IDENTIFIER = ${helper_bundle_id};" "$pbx"; then
        echo "Expected XPC helper bundle id ${helper_bundle_id} in $pbx" >&2
        exit 1
    fi
}

reset_accessibility_grants() {
    confirm_bundle_ids
    echo "Bundle id: ${app_bundle_id}"
    echo "XPC helper bundle id: ${helper_bundle_id}"
    echo "AXIsProcessTrusted() runs in ${helper_bundle_id}."
    echo "tccutil reset Accessibility ${app_bundle_id}"
    if ! tccutil reset Accessibility "$app_bundle_id"; then
        echo "tccutil could not reset ${app_bundle_id}. Run that command in Terminal." >&2
    fi
    echo "tccutil reset Accessibility ${helper_bundle_id}"
    if ! tccutil reset Accessibility "$helper_bundle_id"; then
        echo "tccutil could not reset ${helper_bundle_id}. Run that command in Terminal." >&2
    fi
}

if [[ "$reset_accessibility" -eq 1 ]]; then
    reset_accessibility_grants
    if [[ "$#" -eq 1 ]]; then
        exit 0
    fi
fi

developer_dir="$(xcode-select -p 2>/dev/null || true)"
if [[ "$developer_dir" == *CommandLineTools* || ! -x "${developer_dir}/usr/bin/xcodebuild" ]]; then
    echo "xcodebuild needs the full Xcode, and it can stay closed." >&2
    echo "The active developer directory is: ${developer_dir:-"(none)"}" >&2
    echo "Point the tools at Xcode, then run this again:" >&2
    echo "  sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi
if ! xcodebuild -version >/dev/null 2>&1; then
    echo "xcodebuild needs the full Xcode, and it can stay closed." >&2
    echo "Point the tools at Xcode, then run this again:" >&2
    echo "  sudo xcode-select -s /Applications/Xcode.app" >&2
    exit 1
fi

shopt -s nullglob
projects=( *.xcodeproj )
if [[ ${#projects[@]} -eq 0 ]]; then
    echo "No Xcode project in $root" >&2
    exit 1
fi
project="boringNotch.xcodeproj"
if [[ ! -d "$project" ]]; then
    if [[ ${#projects[@]} -eq 1 ]]; then
        project="${projects[0]}"
    else
        echo "Could not choose a project. Found: ${projects[*]}" >&2
        exit 1
    fi
fi

schemes=()
while IFS= read -r line; do
    [[ -n "$line" ]] && schemes+=("$line")
done < <(xcodebuild -list -project "$project" | awk '
    /^[[:space:]]*Schemes:/ { grab=1; next }
    grab && /^[[:space:]]*$/ { exit }
    grab && NF { gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print }
')
scheme=""
for name in "${schemes[@]+"${schemes[@]}"}"; do
    if [[ "$name" == "boringNotch" ]]; then
        scheme="$name"
        break
    fi
done
if [[ -z "$scheme" ]]; then
    if [[ ${#schemes[@]} -eq 1 ]]; then
        scheme="${schemes[0]}"
    else
        echo "Could not choose a scheme from xcodebuild -list -project $project" >&2
        if [[ ${#schemes[@]} -eq 0 ]]; then
            echo "  (none)" >&2
        else
            printf '  %s\n' "${schemes[@]}" >&2
        fi
        exit 1
    fi
fi

echo "Building $scheme Release from $project"
echo "Derived data: $root/xbuild"
# One argument per array slot. No sdk= condition: brackets and * are
# split by the shell and xcodebuild then looks for a certificate named macosx*]=-.
xcode_args=(
    xcodebuild
    -project "$project"
    -scheme "$scheme"
    -configuration Release
    -derivedDataPath "$root/xbuild"
    CODE_SIGN_STYLE=Manual
    CODE_SIGN_IDENTITY=-
    DEVELOPMENT_TEAM=
    PROVISIONING_PROFILE_SPECIFIER=
    CODE_SIGNING_ALLOWED=NO
    CODE_SIGNING_REQUIRED=NO
    ENABLE_HARDENED_RUNTIME=NO
    build
)
echo "xcodebuild command:"
printf '  %q\n' "${xcode_args[@]}"
"${xcode_args[@]}"

app="$root/xbuild/Build/Products/Release/Notch.app"
if [[ ! -d "$app" ]]; then
    found="$(find "$root/xbuild/Build/Products/Release" -maxdepth 1 -name '*.app' -print -quit)"
    if [[ -z "$found" ]]; then
        echo "The build finished, but no .app was in xbuild/Build/Products/Release" >&2
        exit 1
    fi
    app="$found"
fi

for helper in notch-focus-helper.py notch-agent-hook.py; do
    if [[ ! -f "$app/Contents/Resources/$helper" ]]; then
        echo "The build finished, but $helper was not copied into the app." >&2
        echo "The Copy personal scripts build phase should still run under xcodebuild." >&2
        exit 1
    fi
done

# The build is unsigned (CODE_SIGNING_ALLOWED=NO) so package targets never
# look up a certificate. Sign nested code first, then the XPC helper with its
# entitlements, then the app. --deep is not used: it would replace the helper
# signature and drop those entitlements.
sign_one() {
    local identity="$1"
    local target="$2"
    local entitlements="${3:-}"
    local args=(codesign --force --sign "$identity" --timestamp=none)
    if [[ -n "$entitlements" ]]; then
        args+=(--entitlements "$entitlements")
    fi
    args+=("$target")
    printf 'codesign:'
    printf ' %q' "${args[@]}"
    printf '\n'
    "${args[@]}"
}

sign_bundle() {
    local identity="$1"
    local nested=()
    local item
    while IFS= read -r item; do
        [[ -n "$item" ]] && nested+=("$item")
    done < <(find "$app" -depth \( -name '*.xpc' -o -name '*.framework' -o -name '*.appex' -o -name '*.bundle' -o -name '*.dylib' \) ! -name 'BoringNotchXPCHelper.xpc' -print)
    for item in "${nested[@]+"${nested[@]}"}"; do
        sign_one "$identity" "$item" || return 1
    done
    local helper_xpc="$app/Contents/XPCServices/BoringNotchXPCHelper.xpc"
    if [[ ! -d "$helper_xpc" ]]; then
        echo "BoringNotchXPCHelper.xpc was not inside the app." >&2
        return 1
    fi
    echo "Signing order: nested code, then ${helper_bundle_id}, then ${app_bundle_id}."
    sign_one "$identity" "$helper_xpc" "$helper_entitlements" || return 1
    sign_one "$identity" "$app" "$app_entitlements" || return 1
}

login_keychain() {
    if [[ -f "$HOME/Library/Keychains/login.keychain-db" ]]; then
        echo "$HOME/Library/Keychains/login.keychain-db"
    else
        echo "$HOME/Library/Keychains/login.keychain"
    fi
}

identity_is_present() {
    security find-identity -v -p codesigning 2>/dev/null | grep -F "\"${identity_name}\"" >/dev/null
}

ensure_personal_identity() {
    if identity_is_present; then
        echo "Using existing login-keychain identity: ${identity_name}"
        return 0
    fi
    local keychain tmp pass
    keychain="$(login_keychain)"
    if [[ ! -f "$keychain" ]]; then
        echo "Login keychain not found at $keychain" >&2
        return 1
    fi
    tmp="$(mktemp -d)"
    pass="$(uuidgen 2>/dev/null || echo "notch-personal-local")"
    cat > "$tmp/codesign.cnf" <<'EOF'
[ req ]
distinguished_name = dn
x509_extensions = v3_req
prompt = no
[ dn ]
CN = Notch Personal Local
[ v3_req ]
basicConstraints = critical,CA:TRUE
keyUsage = critical,digitalSignature,keyCertSign
extendedKeyUsage = critical,codeSigning
EOF
    openssl req -new -newkey rsa:2048 -nodes -x509 -days 3650 \
        -config "$tmp/codesign.cnf" -extensions v3_req \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem" >/dev/null \
        || { rm -rf "$tmp"; return 1; }
    openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
        -out "$tmp/cert.p12" -passout "pass:${pass}" >/dev/null \
        || { rm -rf "$tmp"; return 1; }
    security delete-certificate -c "$identity_name" "$keychain" >/dev/null 2>&1 || true
    security import "$tmp/cert.p12" -k "$keychain" -P "$pass" -f pkcs12 -T /usr/bin/codesign >/dev/null \
        || { rm -rf "$tmp"; return 1; }
    security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "$tmp/cert.pem" >/dev/null \
        || { rm -rf "$tmp"; return 1; }
    rm -rf "$tmp"
    identity_is_present
}

app_entitlements="$root/boringNotch/boringNotch.entitlements"
helper_entitlements="$root/BoringNotchXPCHelper/BoringNotchXPCHelper.entitlements"
if [[ ! -f "$app_entitlements" || ! -f "$helper_entitlements" ]]; then
    echo "Missing entitlements file. Refusing to sign without them." >&2
    exit 1
fi

sign_with="-"
if ensure_personal_identity; then
    sign_with="$identity_name"
else
    echo "warning: could not use ${identity_name}. Falling back to ad-hoc signing." >&2
    echo "warning: Accessibility will not survive the next rebuild, because ad-hoc signatures change." >&2
fi

if [[ "$sign_with" != "-" ]]; then
    if ! sign_bundle "$sign_with"; then
        echo "warning: signing with ${identity_name} failed. Falling back to ad-hoc signing." >&2
        echo "warning: Accessibility will not survive the next rebuild, because ad-hoc signatures change." >&2
        sign_bundle "-"
        sign_with="-"
    fi
else
    sign_bundle "-"
fi

plist_id() {
    /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1"
}
built_app_id="$(plist_id "$app/Contents/Info.plist")"
built_helper_id="$(plist_id "$app/Contents/XPCServices/BoringNotchXPCHelper.xpc/Contents/Info.plist")"
echo "Bundle id: ${built_app_id}"
echo "XPC helper bundle id: ${built_helper_id}"
if [[ "$built_app_id" != "$app_bundle_id" || "$built_helper_id" != "$helper_bundle_id" ]]; then
    echo "Built bundle ids do not match the project (${app_bundle_id}, ${helper_bundle_id})." >&2
    exit 1
fi
codesign --verify --verbose=2 "$app"
echo "Designated requirement:"
codesign -d -r- "$app/Contents/XPCServices/BoringNotchXPCHelper.xpc" 2>&1 || true
codesign -d -r- "$app" 2>&1 || true
if [[ "$sign_with" == "-" ]]; then
    echo "Signed ad-hoc. If Accessibility already lists Notch, the grant is for an older signature."
    echo "tccutil reset Accessibility ${app_bundle_id}"
    echo "tccutil reset Accessibility ${helper_bundle_id}"
fi

if pgrep -x Notch >/dev/null 2>&1; then
    osascript -e 'tell application "Notch" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5; do
        pgrep -x Notch >/dev/null 2>&1 || break
        sleep 1
    done
    if pgrep -x Notch >/dev/null 2>&1; then
        killall Notch >/dev/null 2>&1 || true
        sleep 1
    fi
fi

if [[ -w /Applications ]]; then
    dest_dir="/Applications"
else
    dest_dir="$HOME/Applications"
    mkdir -p "$dest_dir"
fi
dest="$dest_dir/Notch.app"
rm -rf "$dest"
ditto "$app" "$dest"

if [[ "$login_item" -eq 1 ]]; then
    if ! osascript - "$dest" <<'APPLESCRIPT'
on run argv
    set appPath to item 1 of argv
    tell application "System Events"
        if exists login item "Notch" then
            delete login item "Notch"
        end if
        make login item at end with properties {path:appPath, hidden:false, name:"Notch"}
    end tell
end run
APPLESCRIPT
    then
        echo "Notch is installed, but the login item was not added." >&2
        echo "Turn on Launch at login in Settings, or allow Terminal to control System Events." >&2
    fi
fi

open "$dest"
echo "Installed $dest"
echo "Notch has no Dock icon. The menu bar slider, or a right-click on the notch, opens Settings and Quit."
