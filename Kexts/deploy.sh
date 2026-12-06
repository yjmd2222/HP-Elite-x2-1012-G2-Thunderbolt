#!/bin/bash
# Build XHC2Hold, XHC2Rescan and XHC2SleepFix (AlpineRidgeXHCI.xcodeproj, target All)
# and optionally install them into the OpenCore EFI.
#
#   ./deploy.sh              build only -> build/Release/*.kext
#   ./deploy.sh --deploy     build, back up the EFI copies, install, verify
#
# Env: CONF (Release|Debug, default Release), ESP (default disk0s1),
#      KEXTS (default /Volumes/EFI/EFI/OC/Kexts).
set -euo pipefail
cd "$(dirname "$0")"
CONF=${CONF:-Release}
NAMES=(XHC2Hold XHC2Rescan XHC2SleepFix)

[ -d MacKernelSDK ] || { echo "missing MacKernelSDK (see README)"; exit 1; }
[ -d Lilu.kext ] || { echo "missing Lilu.kext (see README)"; exit 1; }

xcodebuild -project AlpineRidgeXHCI.xcodeproj -target All -configuration "$CONF" build | tail -n 2
OUT=build/$CONF
for k in "${NAMES[@]}"; do
	plutil -lint "$OUT/$k.kext/Contents/Info.plist" >/dev/null
	printf '%-14s %s\n' "$k" "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$OUT/$k.kext/Contents/Info.plist")"
done
[ "${1:-}" = --deploy ] || { echo "built: $OUT"; exit 0; }

KEXTS=${KEXTS:-/Volumes/EFI/EFI/OC/Kexts}
[ -d "$KEXTS" ] || sudo diskutil mount "${ESP:-disk0s1}" >/dev/null
[ -d "$KEXTS" ] || { echo "EFI kext folder not found: $KEXTS"; exit 1; }
BACKUP=$HOME/kext-backups/$(date +%Y%m%d-%H%M%S)
mkdir -p "$BACKUP"
for k in "${NAMES[@]}"; do
	[ -d "$KEXTS/$k.kext" ] && cp -RX "$KEXTS/$k.kext" "$BACKUP/"
	sudo rm -rf "$KEXTS/$k.kext"
	sudo cp -RX "$OUT/$k.kext" "$KEXTS/"
	diff -r "$OUT/$k.kext" "$KEXTS/$k.kext" >/dev/null && echo "installed $k"
done
echo "previous copies: $BACKUP"
echo "check config.plist Kernel -> Add entries (XHC2Hold after Lilu), then reboot."
