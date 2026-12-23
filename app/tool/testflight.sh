#!/usr/bin/env bash
# iOS release arşivini derler; --upload ile App Store Connect'e (TestFlight) gönderir.
#
#   app/tool/testflight.sh            # derle ve .ipa üret, hiçbir yere gönderme
#   app/tool/testflight.sh --upload   # derle ve TestFlight'a yükle
#
# Gerekenler: Xcode → Settings → Accounts'ta Apple Developer hesabı ve App Store
# Connect'te com.slabarsk.eventmap için açılmış uygulama kaydı.
set -euo pipefail

cd "$(dirname "$0")/.."

upload=false
case "${1:-}" in
  "") ;;
  --upload) upload=true ;;
  *) echo "Bilinmeyen seçenek: $1" >&2; exit 2 ;;
esac

env_file=../.env
[ -f "$env_file" ] || { echo ".env bulunamadı (bkz. .env.example)" >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Uygulamaya yalnızca herkese açık anahtarlar girer; service role ASLA eklenmez.
defines="$work/defines.env"
for key in SUPABASE_URL SUPABASE_ANON_KEY MAPBOX_PUBLIC_TOKEN; do
  line=$(grep -E "^$key=.+" "$env_file" | tail -1) ||
    { echo ".env içinde $key boş" >&2; exit 1; }
  printf '%s\n' "$line" >>"$defines"
done

# Yıl-ay-gün-saat: her yüklemede artan build numarası.
build_number=${BUILD_NUMBER:-$(date +%Y%m%d%H)}

options="$work/ExportOptions.plist"
destination=export
$upload && destination=upload
cat >"$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>$destination</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>H4283QHDKC</string>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
PLIST

flutter build ipa --release \
  --build-number="$build_number" \
  --dart-define-from-file="$defines" \
  --export-options-plist="$options"

if $upload; then
  echo "Yüklendi: build $build_number. Apple işledikten sonra TestFlight sekmesinde görünür."
else
  echo "Hazır: app/build/ios/ipa (build $build_number)"
fi
