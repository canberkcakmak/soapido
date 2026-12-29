#!/bin/bash
# Assembles Soapido.app from the SwiftPM executable. There is no Xcode project.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/sparkle.sh
source "$root/scripts/sparkle.sh"
# shellcheck source=scripts/helper.sh
source "$root/scripts/helper.sh"
configuration="${1:-debug}"
bundle="$root/build/Soapido.app"
# Assembled under a staging name and moved in one step, so a half-built app can never be
# launched.
staging="$root/build/.Soapido.app.staging"

# Swift Build (the default since Swift 6.4) lays resource bundles out differently; this script
# expects SwiftPM's layout.
swift_build=(swift build --package-path "$root/CleanerKit" -c "$configuration" --build-system native)
"${swift_build[@]}" --product SoapidoApp
"${swift_build[@]}" --product "$helper_executable"
binpath="$("${swift_build[@]}" --show-bin-path)"
binary="$binpath/SoapidoApp"
for executable in "$binary" "$binpath/$helper_executable"; do
    if [ ! -x "$executable" ]; then
        echo "build produced no executable at $executable" >&2
        exit 1
    fi
done

# Named, not globbed: a missing bundle has to stop the build.
resourceBundleNames=(CleanerKit_CleanerKit.bundle CleanerKit_SoapidoApp.bundle)
for name in "${resourceBundleNames[@]}"; do
    if [ ! -d "$binpath/$name" ]; then
        echo "no resource bundle $name in $binpath" >&2
        exit 1
    fi
done

# SwiftPM copies the slice of the Sparkle artifact it linked against
# (.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/) beside the
# executable, so this is the framework the binary was built with.
sparkleFramework="$binpath/Sparkle.framework"
if [ ! -f "$sparkleFramework/Versions/B/Sparkle" ]; then
    echo "no Sparkle.framework in $binpath" >&2
    exit 1
fi
sparklePublicKey="$(sparkle_public_key)"

rm -rf "$staging"
trap 'rm -rf "$staging"' EXIT
mkdir -p "$staging/Contents/MacOS" "$staging/Contents/Resources" "$staging/Contents/Frameworks"
cp "$binary" "$staging/Contents/MacOS/Soapido"
cp "$binpath/$helper_executable" "$staging/Contents/MacOS/$helper_executable"
write_helper_plist "$staging"

# ditto keeps the framework's symlinks; a copy that follows them breaks its signature.
embeddedSparkle="$staging/Contents/Frameworks/Sparkle.framework"
ditto "$sparkleFramework" "$embeddedSparkle"
# The XPC services only serve sandboxed apps, and Sparkle's documentation lets an app that is
# not sandboxed remove them ("Removing XPC Services",
# sparkle-project.org/documentation/sandboxing).
rm -rf "$embeddedSparkle/Versions/B/XPCServices" "$embeddedSparkle/XPCServices"

# SwiftPM links the executable to look beside itself (@loader_path); in the bundle the framework
# sits in Contents/Frameworks.
frameworksRpath="@executable_path/../Frameworks"
if ! otool -l "$staging/Contents/MacOS/Soapido" | grep -qF "path $frameworksRpath (offset"; then
    # Its one success message is the warning about that signature.
    if ! rpathOutput="$(install_name_tool -add_rpath "$frameworksRpath" "$staging/Contents/MacOS/Soapido" 2>&1)"; then
        echo "$rpathOutput" >&2
        exit 1
    fi
fi

# Contents/Resources, because that is the first place the app looks and the only place a signed
# bundle may keep a bundle of its own: codesign refuses unsealed contents at the root of an
# .app.
for name in "${resourceBundleNames[@]}"; do
    cp -R "$binpath/$name" "$staging/Contents/Resources/"
done
cp "$root/assets/Soapido.icns" "$staging/Contents/Resources/Soapido.icns"
if [ -f "$root/assets/AppIconAssets/Assets.car" ]; then
    cp "$root/assets/AppIconAssets/Assets.car" "$staging/Contents/Resources/Assets.car"
    cp "$root/assets/AppIconAssets/AppIcon.icns" "$staging/Contents/Resources/AppIcon.icns"
fi


# The only list of shipped languages. An .lproj missing from it falls back to Turkish, and
# Arabic would lose right-to-left layout.
localizations=(tr en de es fr it pt-PT ru ar ja zh-Hans ko)

# macOS shows these prompts itself, so they cannot live in the translation tables. Per language:
# identifier, Downloads, removable volumes, network volumes, Apple events.
usageDescriptions=$(cat <<'USAGE'
tr|Soapido, İndirilenler klasöründeki eski dosyaları listeleyebilmek için bu izni ister. Hiçbir şey siz onaylamadan silinmez.|Soapido, taktığınız disklerdeki çöp kutularını bulabilmek için bu izni ister.|Soapido, ağ birimlerindeki çöp kutularını bulabilmek için bu izni ister.|Soapido, kaldırmayı seçtiğiniz uygulamayı Finder aracılığıyla Çöp Kutusu’na taşımak için bu izni ister. Finder gerekirse parolanızı sorar ve Geri Koy çalışır.
en|Soapido asks for this so it can list old files in your Downloads folder. Nothing is deleted until you approve it.|Soapido asks for this so it can find the trash bins on disks you plug in.|Soapido asks for this so it can find the trash bins on network volumes.|Soapido asks for this to move an application you chose to uninstall to the Trash through Finder. Finder asks for your password where needed, and Put Back works.
de|Soapido bittet darum, um alte Dateien im Ordner „Downloads“ auflisten zu können. Nichts wird gelöscht, bevor Sie es bestätigen.|Soapido bittet darum, um die Papierkörbe auf angeschlossenen Volumes finden zu können.|Soapido bittet darum, um die Papierkörbe auf Netzwerkvolumes finden zu können.|Soapido bittet darum, um ein Programm, das Sie deinstallieren möchten, über den Finder in den Papierkorb zu legen. Der Finder fragt bei Bedarf nach Ihrem Passwort, und „Zurücklegen“ funktioniert.
es|Soapido pide este permiso para poder listar los archivos antiguos de tu carpeta Descargas. No se elimina nada sin que lo apruebes.|Soapido pide este permiso para poder encontrar las papeleras de los discos que conectas.|Soapido pide este permiso para poder encontrar las papeleras de los volúmenes de red.|Soapido pide este permiso para mover a la Papelera, a través del Finder, la app que eliges desinstalar. El Finder te pide la contraseña cuando hace falta y «Devolver» funciona.
fr|Soapido demande cette autorisation afin de lister les anciens fichiers de votre dossier Téléchargements. Rien n’est supprimé sans votre accord.|Soapido demande cette autorisation afin de trouver les corbeilles des disques que vous connectez.|Soapido demande cette autorisation afin de trouver les corbeilles des volumes réseau.|Soapido demande cette autorisation pour placer dans la Corbeille, via le Finder, l’app que vous choisissez de désinstaller. Le Finder demande votre mot de passe si nécessaire, et « Remettre » fonctionne.
it|Soapido chiede questa autorizzazione per elencare i file vecchi nella cartella Download. Non viene eliminato nulla senza la tua approvazione.|Soapido chiede questa autorizzazione per trovare i Cestini dei dischi che colleghi.|Soapido chiede questa autorizzazione per trovare i Cestini dei volumi di rete.|Soapido chiede questa autorizzazione per spostare nel Cestino, tramite il Finder, l’app che scegli di disinstallare. Il Finder chiede la password quando serve e «Ripristina» funziona.
pt-PT|O Soapido pede esta autorização para listar ficheiros antigos na pasta Transferências. Nada é eliminado sem a sua aprovação.|O Soapido pede esta autorização para encontrar as Reciclagens dos discos que liga.|O Soapido pede esta autorização para encontrar as Reciclagens dos volumes de rede.|O Soapido pede esta autorização para mover para a Reciclagem, através do Finder, a aplicação que escolhe desinstalar. O Finder pede a sua palavra-passe quando necessário e «Pôr de volta» funciona.
ru|Soapido запрашивает это разрешение, чтобы показать старые файлы в папке «Загрузки». Ничего не удаляется без вашего подтверждения.|Soapido запрашивает это разрешение, чтобы находить Корзины на подключаемых дисках.|Soapido запрашивает это разрешение, чтобы находить Корзины на сетевых томах.|Soapido запрашивает это разрешение, чтобы через Finder перемещать в Корзину программу, которую вы решили удалить. Finder при необходимости спросит пароль, а «Вернуть» будет работать.
ar|يطلب Soapido هذا الإذن ليتمكّن من عرض الملفات القديمة في مجلد التنزيلات. لا يُحذف أي شيء قبل أن توافق عليه.|يطلب Soapido هذا الإذن ليتمكّن من العثور على سلال المهملات في الأقراص التي توصّلها.|يطلب Soapido هذا الإذن ليتمكّن من العثور على سلال المهملات في وحدات التخزين الشبكية.|يطلب Soapido هذا الإذن لينقل التطبيق الذي تختار إزالته إلى سلة المهملات عبر Finder. يطلب Finder كلمة السر عند الحاجة، ويعمل خيار «إرجاع».
ja|「ダウンロード」フォルダ内の古いファイルを一覧表示するために、Soapido がこのアクセスを求めています。承認するまで何も削除されません。|接続したディスクのゴミ箱を見つけるために、Soapido がこのアクセスを求めています。|ネットワークボリュームのゴミ箱を見つけるために、Soapido がこのアクセスを求めています。|アンインストールを選んだアプリを Finder 経由でゴミ箱に入れるために、Soapido がこのアクセスを求めています。必要なときは Finder がパスワードを尋ね、「戻す」も使えます。
zh-Hans|Soapido 需要此权限，以便列出“下载”文件夹中的旧文件。未经你确认，不会删除任何内容。|Soapido 需要此权限，以便查找所接移动磁盘上的废纸篓。|Soapido 需要此权限，以便查找网络宗卷上的废纸篓。|Soapido 需要此权限，以便通过访达将你选择卸载的 App 移到废纸篓。必要时访达会询问你的密码，且可以“放回原处”。
ko|Soapido는 다운로드 폴더의 오래된 파일을 나열하기 위해 이 권한을 요청합니다. 승인하기 전에는 아무것도 삭제되지 않습니다.|Soapido는 연결한 디스크의 휴지통을 찾기 위해 이 권한을 요청합니다.|Soapido는 네트워크 볼륨의 휴지통을 찾기 위해 이 권한을 요청합니다.|Soapido는 제거하기로 선택한 앱을 Finder를 통해 휴지통으로 옮기기 위해 이 권한을 요청합니다. 필요하면 Finder가 암호를 묻고, ‘되돌려 놓기’도 사용할 수 있습니다.
USAGE
)

IFS='|' read -r _ trDownloads trRemovable trNetwork trEvents <<<"$(printf '%s\n' "$usageDescriptions" | grep '^tr|')"

localizationEntries=""
for localization in "${localizations[@]}"; do
    localizationEntries+="<string>$localization</string>"
done

version="${SOAPIDO_VERSION:-0.1.0}"
build="${SOAPIDO_BUILD:-1}"

# SUEnableAutomaticChecks is set so Sparkle never puts its own question: the onboarding offers
# the choice instead, switched on.

cat > "$staging/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Soapido</string>
    <key>CFBundleIdentifier</key><string>com.canberkcakmak.soapido</string>
    <key>CFBundleName</key><string>Soapido</string>
    <key>CFBundleDevelopmentRegion</key><string>tr</string>
    <key>CFBundleLocalizations</key>
    <array>${localizationEntries}</array>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>NSAccentColorName</key><string>AccentColor</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${version}</string>
    <key>CFBundleVersion</key><string>${build}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSDownloadsFolderUsageDescription</key><string>${trDownloads}</string>
    <key>NSRemovableVolumesUsageDescription</key><string>${trRemovable}</string>
    <key>NSNetworkVolumesUsageDescription</key><string>${trNetwork}</string>
    <key>NSAppleEventsUsageDescription</key><string>${trEvents}</string>
    <key>SUFeedURL</key><string>${sparkle_feed_url}</string>
    <key>SUPublicEDKey</key><string>${sparklePublicKey}</string>
    <key>SUScheduledCheckInterval</key><integer>86400</integer>
    <key>SUEnableAutomaticChecks</key><true/>
</dict>
</plist>
PLIST

while IFS='|' read -r localization downloads removable network events; do
    [ -z "$localization" ] && continue
    mkdir -p "$staging/Contents/Resources/$localization.lproj"
    cat > "$staging/Contents/Resources/$localization.lproj/InfoPlist.strings" <<STRINGS
"NSDownloadsFolderUsageDescription" = "$downloads";
"NSRemovableVolumesUsageDescription" = "$removable";
"NSNetworkVolumesUsageDescription" = "$network";
"NSAppleEventsUsageDescription" = "$events";
STRINGS
done <<<"$usageDescriptions"

for name in "${resourceBundleNames[@]}"; do
    if [ ! -d "$staging/Contents/Resources/$name" ]; then
        echo "the packaged app carries no $name" >&2
        exit 1
    fi
done

# Every @rpath library has to be in Contents/Frameworks: one found only in the local Swift
# toolchain would work here and fail elsewhere.
if ! otool -l "$staging/Contents/MacOS/Soapido" | grep -qF "path $frameworksRpath (offset"; then
    echo "the packaged app has no $frameworksRpath rpath" >&2
    exit 1
fi
while read -r library; do
    if [ ! -f "$staging/Contents/Frameworks/${library#@rpath/}" ]; then
        echo "the packaged app cannot load $library from Contents/Frameworks" >&2
        exit 1
    fi
done < <(otool -L "$staging/Contents/MacOS/Soapido" | sed -nE 's|^[[:space:]]+(@rpath/[^ ]+) \(.*|\1|p')

# A declared language without its files would silently show Turkish, so it fails the build.
for localization in "${localizations[@]}"; do
    if [ ! -f "$staging/Contents/Resources/$localization.lproj/InfoPlist.strings" ]; then
        echo "no InfoPlist.strings for $localization" >&2
        exit 1
    fi
    # SwiftPM lowercases the directory name it copies into the resource bundle.
    folded="$(echo "$localization" | tr '[:upper:]' '[:lower:]')"
    tables="$staging/Contents/Resources/CleanerKit_CleanerKit.bundle/$folded.lproj"
    # Both files: a count reaches a sentence through the .stringsdict alone, so a language that
    # ships without one prints its plural keys bare.
    for table in Localizable.strings Localizable.stringsdict; do
        if [ ! -f "$tables/$table" ]; then
            echo "no $table for $localization in the packaged app" >&2
            exit 1
        fi
    done
done

# macOS ties privacy permissions to the signature: an unsigned or differently signed build asks
# for all of them again. The identity is therefore chosen by team. Set SOAPIDO_TEAM_ID to use
# your own.
team="${SOAPIDO_TEAM_ID:-5RPVS9NAK7}"
# Signed by the certificate's hash: codesign fails to find a name with a non-ASCII letter in it.
identity=""
identityName=""
while IFS='|' read -r hash candidate; do
    [ -n "$candidate" ] || continue
    certificateTeam="$(security find-certificate -c "$candidate" -p 2>/dev/null \
        | openssl x509 -noout -subject 2>/dev/null \
        | tr ',/' '\n\n' | sed -n 's/^ *OU=//p' | head -1)"
    if [ "$certificateTeam" = "$team" ]; then identity="$hash"; identityName="$candidate"; break; fi
done <<EOF
$(security find-identity -v -p codesigning 2>/dev/null | sed -nE 's/^ *[0-9]+\) ([0-9A-F]{40}) "(Apple Development: .*)"/\1|\2/p')
EOF

# Inside out, never --deep: Sparkle's nested code and the helper first, then the app.
sign_bundle() {
    sign_sparkle "$staging" "$1" --timestamp=none \
        && sign_helper "$staging" "$1" --timestamp=none \
        && codesign --force --timestamp=none --sign "$1" "$staging"
}

if [ -n "$identity" ] && signingOutput="$(sign_bundle "$identity" 2>&1)"; then
    echo "signed for team $team: $identityName" >&2
else
    if [ -n "$identity" ]; then
        printf '%s\n' "$signingOutput" >&2
        echo "signing failed with $identityName; signing ad hoc, so TCC will re-prompt on every rebuild" >&2
    else
        echo "no codesigning identity for team $team; signing ad hoc, so TCC will re-prompt on every rebuild" >&2
    fi
    # The rpath change voided the signature, and Apple silicon kills an executable with a broken
    # one.
    if ! signingOutput="$(sign_bundle - 2>&1)"; then
        printf '%s\n' "$signingOutput" >&2
        exit 1
    fi
fi
codesign --verify --strict "$staging"

rm -rf "$bundle"
mv "$staging" "$bundle"

echo "$bundle"
