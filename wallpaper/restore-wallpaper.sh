#!/usr/bin/env bash
# restore-wallpaper.sh
# Restores the last live wallpaper on login (mpvpaper + lock frame + optional pywal).
# Call from hyprland.conf:
#   exec-once = ~/.config/quickshell/wallpaper/restore-wallpaper.sh
# or from any autostart mechanism.

set -euo pipefail

CACHE="${HOME}/.cache/quickshell"
CURRENT="${CACHE}/current_wallpaper"
LOCK="${CACHE}/lock_wallpaper.png"
THUMBDIR="${CACHE}/thumbs"

mkdir -p "$CACHE" "$THUMBDIR"

# Nothing to restore
[[ -f "$CURRENT" ]] || exit 0
WP="$(cat "$CURRENT")"
[[ -n "$WP" && -f "$WP" ]] || exit 0

# Ensure we have a still frame for the lock screen
if [[ ! -f "$LOCK" ]]; then
	if command -v ffmpeg >/dev/null 2>&1; then
		ffmpeg -y -ss 00:00:01 -i "$WP" -frames:v 1 -q:v 2 "$LOCK" >/dev/null 2>&1 ||
			ffmpeg -y -i "$WP" -frames:v 1 -q:v 2 "$LOCK" >/dev/null 2>&1 || true
	elif command -v ffmpegthumbnailer >/dev/null 2>&1; then
		ffmpegthumbnailer -i "$WP" -o "$LOCK" -s 0 -q 8 2>/dev/null || true
	fi
fi

# Optional: re-apply pywal colors from the lock frame
# (uncomment if you want colors restored even when the picker wasn't used)
# if command -v wal >/dev/null 2>&1 && [[ -f "$LOCK" ]]; then
#     wal -i "$LOCK" -n -q
# fi

# Stop any previous instance
pkill -x mpvpaper 2>/dev/null || true
sleep 0.2

# Launch mpvpaper on every monitor
OPTS="loop panscan=1.0 no-audio hwdec=auto scale=ewa_lanczossharp"
MONS=$(hyprctl monitors -j 2>/dev/null | jq -r '.[].name' 2>/dev/null || true)
if [[ -z "$MONS" ]]; then
	MONS="DP-1 HDMI-A-1"
fi

for mon in $MONS; do
	setsid mpvpaper -o "$OPTS" "$mon" "$WP" >/dev/null 2>&1 &
done

echo "Restored live wallpaper: $WP"
