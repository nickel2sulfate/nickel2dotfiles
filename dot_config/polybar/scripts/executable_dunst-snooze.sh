#!/bin/sh

case "$1" in
    --toggle)
        dunstctl set-paused toggle
        ;;
    *)
        if [ "$(dunstctl is-paused)" = "true" ]; then
            echo "%{F#585b70}%{F-}"
        else
           echo "%{F#cdd6f4}%{O3}%{O4}%{F-}"
        fi
        ;;
esac