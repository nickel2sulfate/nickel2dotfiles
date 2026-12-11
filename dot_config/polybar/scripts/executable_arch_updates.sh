#!/usr/bin/env bash
set -uo pipefail

count() { grep -c '[^[:space:]]' || true; }

cache="${XDG_CACHE_HOME:-$HOME/.cache}/polybar/updates-aur"
mkdir -p "$(dirname "$cache")"

updates_arch=$(checkupdates 2> /dev/null | count)

errfile=$(mktemp)
aur_out=$(yay -Qum 2>"$errfile")
if grep -q 'request failed' "$errfile"; then
    updates_aur=$(cat "$cache" 2> /dev/null || echo 0)
else
    updates_aur=$(printf '%s\n' "$aur_out" | count)
    printf '%s\n' "$updates_aur" > "$cache"
fi
rm -f "$errfile"

echo " 󰚰 : $((updates_arch + updates_aur))"
