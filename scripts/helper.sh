# shellcheck shell=bash
# Sourced by build-app.sh and release.sh: where the root helper sits in the bundle and how it is
# signed.

helper_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
helper_label="$(sed -nE 's/.*static let label = "([^"]+)".*/\1/p' \
    "$helper_root/CleanerKit/Sources/SoapidoHelperInterface/PrivilegedHelping.swift")"
if [ -z "$helper_label" ]; then
    echo "no helper label in PrivilegedHelping.swift" >&2
    exit 1
fi
helper_executable="SoapidoHelper"

# SMAppService looks for the daemon's plist here, and BundleProgram is relative to the app
# bundle.
#   write_helper_plist <app>
write_helper_plist() {
    mkdir -p "$1/Contents/Library/LaunchDaemons"
    cat > "$1/Contents/Library/LaunchDaemons/$helper_label.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$helper_label</string>
    <key>BundleProgram</key><string>Contents/MacOS/$helper_executable</string>
    <key>MachServices</key>
    <dict><key>$helper_label</key><true/></dict>
    <key>AssociatedBundleIdentifiers</key>
    <array><string>com.canberkcakmak.soapido</string></array>
</dict>
</plist>
PLIST
}

# A bare executable takes its file name as its signing identifier; the app only talks to a
# helper that carries the label.
#   sign_helper <app> <identity> [codesign option...]
sign_helper() {
    local app="$1" identity="$2"
    shift 2
    codesign --force --sign "$identity" --identifier "$helper_label" "$@" "$app/Contents/MacOS/$helper_executable"
}
