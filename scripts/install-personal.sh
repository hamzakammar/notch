#!/bin/bash
# Build the personal Notch Release app without opening Xcode, ad-hoc sign it,
# and replace the copy in Applications. Xcode itself can stay closed.
# Command Line Tools alone are not enough.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

login_item=0
if [[ "${1:-}" == "--login" ]]; then
    login_item=1
elif [[ $# -gt 0 ]]; then
    echo "Usage: ./scripts/install-personal.sh [--login]" >&2
    exit 1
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
# look up a certificate. Sign the XPC helper first, with its entitlements,
# then every other nested bundle, then the app. --deep is not used on the
# app: it would replace the helper signature and drop those entitlements.
sign_adhoc() {
    local target="$1"
    local entitlements="${2:-}"
    local args=(codesign --force --sign - --timestamp=none)
    if [[ -n "$entitlements" ]]; then
        args+=(--entitlements "$entitlements")
    fi
    args+=("$target")
    printf 'codesign:'
    printf ' %q' "${args[@]}"
    printf '\n'
    "${args[@]}"
}

app_entitlements="$root/boringNotch/boringNotch.entitlements"
helper_entitlements="$root/BoringNotchXPCHelper/BoringNotchXPCHelper.entitlements"
if [[ ! -f "$app_entitlements" || ! -f "$helper_entitlements" ]]; then
    echo "Missing entitlements file. Refusing to sign without them." >&2
    exit 1
fi

nested=()
while IFS= read -r item; do
    [[ -n "$item" ]] && nested+=("$item")
done < <(find "$app" -depth \( -name '*.xpc' -o -name '*.framework' -o -name '*.appex' -o -name '*.bundle' -o -name '*.dylib' \) -print)
for item in "${nested[@]+"${nested[@]}"}"; do
    case "$item" in
        */BoringNotchXPCHelper.xpc)
            sign_adhoc "$item" "$helper_entitlements"
            ;;
        *)
            sign_adhoc "$item"
            ;;
    esac
done
sign_adhoc "$app" "$app_entitlements"
codesign --verify --verbose=2 "$app"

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
