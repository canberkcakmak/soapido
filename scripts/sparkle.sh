# shellcheck shell=bash
# The variables are read by the scripts that source this file.
# shellcheck disable=SC2034
# Sourced, never run: what the build, release and update scripts share about Sparkle.

sparkle_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

sparkle_site="https://soapido.com"
# Each is a directory on the server and the same path under the site.
sparkle_downloads="downloads"
sparkle_updates="updates"
sparkle_feed_url="$sparkle_site/$sparkle_updates/appcast.xml"
sparkle_full_release_notes="release-notes.html"

# Every released DMG with its release notes. generate_appcast reads the whole directory on each
# run, so it is kept between releases, never cleaned.
sparkle_archive="$sparkle_root/build/updates"
sparkle_public_key_file="$sparkle_root/assets/sparkle-public-key.txt"
# The login keychain entry generate_keys stored the private key under.
sparkle_key_account="soapido"
# The only team an update may be signed by.
sparkle_signing_team="5RPVS9NAK7"

# The public half of the EdDSA key.
sparkle_public_key() {
    local key
    key="$(tr -d '[:space:]' < "$sparkle_public_key_file")" || return 1
    if [[ ! "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
        echo "$sparkle_public_key_file holds no base64 Ed25519 public key" >&2
        return 1
    fi
    printf '%s\n' "$key"
}

# Signs the code Sparkle nests in its framework, innermost first, in the order Sparkle documents
# (sparkle-project.org/documentation/sandboxing, "Code Signing"); the caller signs the app
# itself afterwards with its own options.
#   sign_sparkle <app> <identity> [codesign option...]
sign_sparkle() {
    local framework="$1/Contents/Frameworks/Sparkle.framework" identity="$2"
    shift 2
    local code
    for code in "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app" "$framework"; do
        codesign --force --sign "$identity" "$@" "$code" || return 1
    done
}

# What the feed in the archive needs on the server, as "<server directory> <local file>" lines:
# every file the feed links to, then the feed itself, so an upload in this order never publishes
# a feed ahead of its files.
#   sparkle_publish_set [archive directory, default build/updates]
sparkle_publish_set() {
    local archive="${1:-$sparkle_archive}"
    local appcast="$archive/appcast.xml" links url directory file
    if [ ! -f "$appcast" ]; then
        echo "no $appcast; run scripts/make-appcast.sh first" >&2
        return 1
    fi
    if ! links="$(grep -oE "${sparkle_site//./\\.}/($sparkle_downloads|$sparkle_updates)/[^\"<[:space:]/]+" "$appcast")"; then
        echo "$appcast links no file under $sparkle_site" >&2
        return 1
    fi
    while IFS= read -r url; do
        directory="${url#"$sparkle_site/"}"
        directory="${directory%%/*}"
        file="$archive/${url##*/}"
        if [ ! -f "$file" ]; then
            echo "the feed links $url, but $file is missing" >&2
            return 1
        fi
        printf '%s %s\n' "$directory" "$file"
    done < <(printf '%s\n' "$links" | sort -u)
    printf '%s %s\n' "$sparkle_updates" "$appcast"
}
