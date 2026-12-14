#!/usr/bin/env bash
# The script shows every GPU it detects. A single GPU is shown simply as
# "GPU <load> <temp>"; with multiple GPUs the vendor is included before each
# readout so they are distinguishable.
#
# Only the ramp glyphs are colored: teal normally, warn color at the
# load/temperature threshold. The numeric text keeps the module foreground.

set -u


# Optional environment variables:
#   GPU_WARN_LOAD=90       # percent
#   GPU_WARN_TEMP=80       # celsius
#   GPU_LOAD_COLOR=#94e2d5
#   GPU_TEMP_COLOR=#94e2d5
#   GPU_WARN_COLOR=#f38ba8
#   GPU_SHOW_TEMP=1
#   GPU_SHOW_POWER=0
WARN_LOAD="${GPU_WARN_LOAD:-90}"
WARN_TEMP="${GPU_WARN_TEMP:-80}"
LOAD_COLOR="${GPU_LOAD_COLOR:-#94e2d5}"
TEMP_COLOR="${GPU_TEMP_COLOR:-#94e2d5}"
WARN_COLOR="${GPU_WARN_COLOR:-#f38ba8}"
SHOW_TEMP="${GPU_SHOW_TEMP:-1}"
SHOW_POWER="${GPU_SHOW_POWER:-0}"

[[ "$WARN_LOAD" =~ ^[0-9]+$ ]] || WARN_LOAD=90
[[ "$WARN_TEMP" =~ ^[0-9]+$ ]] || WARN_TEMP=80

#    Ramps
RAMP=("󰪞" "󰪟" "󰪠" "󰪡" "󰪢" "󰪣" "󰪤" "󰪥")
TEMP_RAMP=("" "" "")

gpus=()

add_gpu() {
    # vendor|load|temp|power
    gpus+=("$1|$2|$3|$4")
}

#trim extra space in loadout
trim() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

# Notes:
#   - AMD is read from /sys/class/drm/card*/device (gpu_busy_percent + hwmon).
#   - Intel uses intel_gpu_top when available, otherwise the GPU frequency
#     ratio is used as a rough load value.
#   - NVIDIA is read through nvidia-smi when available, with a sysfs
#     temperature-only fallback.
# ---------------------------------------------------------------------------
# NVIDIA: nvidia-smi is the portable source of load/temp/power.
# ---------------------------------------------------------------------------
have_nvidia_smi=0

if command -v nvidia-smi >/dev/null 2>&1; then
    nvidia_smi_out="$(
        nvidia-smi \
            --query-gpu=index,utilization.gpu,temperature.gpu,power.draw \
            --format=csv,noheader,nounits 2>/dev/null
    )" || nvidia_smi_out=""

    if [[ -n "$nvidia_smi_out" ]]; then
        have_nvidia_smi=1

        while IFS=',' read -r _ util temp power; do
            util="$(trim "$util")"
            temp="$(trim "$temp")"
            power="$(trim "$power")"

            # nvidia-smi reports [N/A] or [Not Supported] on some cards.
            [[ "$util" =~ ^[0-9]+$ ]] || util=""
            [[ "$temp" =~ ^[0-9]+$ ]] || temp=""
            if [[ "$power" =~ ^[0-9.]+$ ]]; then
                power="$(awk -v p="$power" 'BEGIN { printf "%.0f", p }')"
            else
                power=""
            fi

            add_gpu "NVIDIA" "$util" "$temp" "$power"
        done <<<"$nvidia_smi_out"
    fi
fi


# ---------------------------------------------------------------------------
# AMD / Intel / other DRM devices from sysfs.
# ---------------------------------------------------------------------------
for card in /sys/class/drm/card[0-9]*; do
    # Skip connector entries such as card1-DP-1.
    [[ "$(basename "$card")" =~ ^card[0-9]+$ ]] || continue
    [[ -d "$card/device" ]] || continue

    dev="$(readlink -f "$card/device" 2>/dev/null)" || continue
    [[ -n "$dev" ]] || continue

    vendor_id="$(cat "$dev/vendor" 2>/dev/null || true)"
    driver="$(basename "$(readlink -f "$dev/driver" 2>/dev/null)" 2>/dev/null || true)"

    # NVIDIA was already collected through nvidia-smi, but fall back to
    # sysfs (temperature only) when nvidia-smi is unavailable.
    [[ "$vendor_id" == "0x10de" && "$have_nvidia_smi" == "1" ]] && continue

    case "$vendor_id" in
        0x1002) vendor="AMD" ;;
        0x8086) vendor="Intel" ;;
        0x10de) vendor="NVIDIA" ;;
        0x1af4) vendor="Virtio" ;;
        *)      vendor="${vendor_id:-GPU}" ;;
    esac

    # --- load -------------------------------------------------------------
    load=""

    case "$driver" in
        amdgpu)
            for f in "$card/device/gpu_busy_percent" "$card/device/mem_busy_percent"; do
                [[ -r "$f" ]] || continue
                load="$(<"$f")"
                [[ "$load" =~ ^[0-9]+$ ]] && break
                load=""
            done
            ;;
        i915|xe)
            # Real utilization via intel_gpu_top; often requires root.
            if command -v intel_gpu_top >/dev/null 2>&1; then
                load="$(
                    intel_gpu_top -J -l 1 -o - 2>/dev/null |
                        awk '
                            /"Render\/3D"/ { seen = 1 }
                            seen && /"busy"/ {
                                gsub(/[^0-9.]/, "", $NF)
                                print int($NF)
                                exit
                            }
                        '
                )"
            fi

            # Fallback: current/max frequency as a rough load proxy.
            if [[ -z "$load" ]]; then
                act=""
                max=""

                for f in \
                    "$card/gt_act_freq_mhz" \
                    "$card/device/gt_act_freq_mhz" \
                    "$card/gt/gt0/gt_act_freq_mhz"
                do
                    [[ -r "$f" ]] && { act="$(<"$f")"; break; }
                done

                for f in \
                    "$card/gt_max_freq_mhz" \
                    "$card/device/gt_max_freq_mhz" \
                    "$card/gt/gt0/gt_max_freq_mhz"
                do
                    [[ -r "$f" ]] && { max="$(<"$f")"; break; }
                done

                if [[ "$act" =~ ^[0-9]+$ && "$max" =~ ^[0-9]+$ && "$max" -gt 0 ]]; then
                    load=$((act * 100 / max))
                fi
            fi
            ;;
    esac

    # --- temperature ------------------------------------------------------
    temp=""
    for f in "$card/device/hwmon/hwmon"*/temp*_input; do
        [[ -r "$f" ]] || continue
        v="$(<"$f")"
        [[ "$v" =~ ^[0-9]+$ ]] || continue
        v=$((v / 1000))
        if [[ -z "$temp" || "$v" -gt "$temp" ]]; then
            temp="$v"
        fi
    done

    # --- power ------------------------------------------------------------
    power=""
    if [[ "$SHOW_POWER" == "1" ]]; then
        for f in \
            "$card/device/hwmon/hwmon"*/power1_average \
            "$card/device/hwmon/hwmon"*/power1_input
        do
            [[ -r "$f" ]] || continue
            v="$(<"$f")"
            [[ "$v" =~ ^[0-9]+$ ]] || continue
            power="$(awk -v uw="$v" 'BEGIN { printf "%.0f", uw / 1000000 }')"
            break
        done
    fi

    add_gpu "$vendor" "$load" "$temp" "$power"
done

format_gpu() {
    local entry="$1"
    local vendor load temp power out idx temp_idx load_color temp_color

    IFS='|' read -r vendor load temp power <<<"$entry"

    if [[ "$load" =~ ^[0-9]+$ ]]; then
        idx=$((load * 7 / 100))
        ((idx < 0)) && idx=0
        ((idx > 7)) && idx=7

        if ((load >= WARN_LOAD)); then
            load_color="$WARN_COLOR"
        else
            load_color="$LOAD_COLOR"
        fi

        out="%{F${load_color}}${RAMP[$idx]}%{F-} ${load}%"
    else
        out="%{F${LOAD_COLOR}}${RAMP[0]}%{F-} n/a"
    fi

    if [[ "$SHOW_TEMP" == "1" && "$temp" =~ ^[0-9]+$ ]]; then
        temp_idx=0
        ((temp >= 60)) && temp_idx=1
        ((temp >= WARN_TEMP)) && temp_idx=2

        if ((temp >= WARN_TEMP)); then
            temp_color="$WARN_COLOR"
        else
            temp_color="$TEMP_COLOR"
        fi

        out+=" %{F${temp_color}}${TEMP_RAMP[$temp_idx]}%{F-} ${temp}°C"
    fi

    if [[ "$SHOW_POWER" == "1" && "$power" =~ ^[0-9]+$ ]]; then
        out+=" ${power}W"
    fi

    printf '%s' "$out"
}

if ((${#gpus[@]} == 0)); then
    printf 'GPU n/a'
    exit 0
fi

line="GPU"
first=1
for g in "${gpus[@]}"; do
    IFS='|' read -r vendor load temp power <<<"$g"

    if ((${#gpus[@]} > 1)); then
        entry="${vendor} $(format_gpu "$g")"
    else
        entry="$(format_gpu "$g")"
    fi

    if ((first)); then
        line+=" $entry"
        first=0
    else
        line+="  $entry"
    fi
done

printf '%s' "$line"
