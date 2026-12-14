#!/usr/bin/env bash
# Show Load for various GPUs

set -u

WARN_LOAD="${GPU_WARN_LOAD:-90}"
LOAD_COLOR="${GPU_LOAD_COLOR:-#94e2d5}"
WARN_COLOR="${GPU_WARN_COLOR:-#f38ba8}"

[[ "$WARN_LOAD" =~ ^[0-9]+$ ]] || WARN_LOAD=90

#    Ramps
RAMP=("󰪞" "󰪟" "󰪠" "󰪡" "󰪢" "󰪣" "󰪤" "󰪥")

declare -A VENDOR=([0x10de]=NVIDIA [0x1002]=AMD [0x8086]=Intel)

gpus=() # vendor|load

# NVIDIA -------------------------------------------------------------------
have_nvidia_smi=0

if command -v nvidia-smi >/dev/null 2>&1; then
    while read -r load; do
        [[ "$load" =~ ^[0-9]+$ ]] || load=""
        gpus+=("NVIDIA|$load")
    done < <(nvidia-smi --query-gpu=utilization.gpu --format=csv,noheader,nounits 2>/dev/null)
fi

for card in /sys/class/drm/card[0-9]*; do
    # Connector entries (card1-DP-1) have no vendor file; this skips them.
    [[ -r "$card/device/vendor" ]] || continue

    vendor_id="$(<"$card/device/vendor")"
    vendor="${VENDOR[$vendor_id]:-}"
    [[ -n "$vendor" ]] || continue
    [[ "$vendor_id" == "0x10de" ]] && continue   # handled by nvidia-smi

    load=""

    if [[ "$vendor_id" == "0x1002" ]]; then
        for f in "$card/device/gpu_busy_percent" "$card/device/mem_busy_percent"; do
            [[ -r "$f" ]] && load="$(<"$f")"
            [[ "$load" =~ ^[0-9]+$ ]] && break
            load=""
        done
    else
        # Intel: intel_gpu_top when permitted, else current/max frequency.
        if command -v intel_gpu_top >/dev/null 2>&1; then
            load="$(intel_gpu_top -J -l 1 -o - 2>/dev/null |
                awk '/"Render\/3D"/ { seen = 1 }
                     seen && /"busy"/ { gsub(/[^0-9.]/, "", $NF); print int($NF); exit }')"
        fi

        if [[ -z "$load" ]]; then
            act=""
            max=""
            for f in "$card/gt_act_freq_mhz" "$card/device/gt_act_freq_mhz" "$card/gt/gt0/gt_act_freq_mhz"; do
                [[ -r "$f" ]] && { act="$(<"$f")"; break; }
            done
            for f in "$card/gt_max_freq_mhz" "$card/device/gt_max_freq_mhz" "$card/gt/gt0/gt_max_freq_mhz"; do
                [[ -r "$f" ]] && { max="$(<"$f")"; break; }
            done
            [[ "$act" =~ ^[0-9]+$ && "$max" =~ ^[0-9]+$ && "$max" -gt 0 ]] &&
                load=$((act * 100 / max))
        fi
    fi

    gpus+=("$vendor|$load")
done

fmt() {
    local load="$1" idx color

    if [[ "$load" =~ ^[0-9]+$ ]]; then
        idx=$((load * 7 / 100))
        ((idx > 7)) && idx=7
        color="$LOAD_COLOR"
        ((load >= WARN_LOAD)) && color="$WARN_COLOR"
        printf '%%{F%s}%s%%{F-} %s%%' "$color" "${RAMP[$idx]}" "$load"
    else
        printf '%%{F%s}%s%%{F-} n/a' "$LOAD_COLOR" "${RAMP[0]}"
    fi
}

((${#gpus[@]})) || { printf 'GPU n/a'; exit 0; }

out="GPU"
for g in "${gpus[@]}"; do
    IFS='|' read -r vendor load <<<"$g"
    if ((${#gpus[@]} > 1)); then
        out+=" $vendor $(fmt "$load")"
    else
        out+=" $(fmt "$load")"
    fi
done

printf '%s' "$out"