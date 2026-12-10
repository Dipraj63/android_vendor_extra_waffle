#!/vendor/bin/sh
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Post-boot thermal & display hardware unthrottler for OnePlus 12 (waffle / SM8650).
# Executed by `service vendor.waffle-unthrottled` in `u:r:vendor_qti_init_shell:s0`
# after `init.kernel.post_boot-pineapple_default_2_3_2_1.sh` completes.
# Dynamic CPU / WALT / core_ctl / GPU / Bus / UFS profile tuning is managed by
# Fix 04 (`init.waffle.perf.sh`).
#

write_node() {
    node="$1"
    val="$2"
    if [ -e "$node" ] && [ -w "$node" ]; then
        echo "$val" > "$node" 2>/dev/null
    fi
}

read_first_int() {
    node="$1"
    fallback="$2"
    if [ -r "$node" ]; then
        set -- $(cat "$node" 2>/dev/null)
        if [ -n "$1" ]; then
            echo "$1"
            return
        fi
    fi
    echo "$fallback"
}

# ---------------------------------------------------------------------------
# 1. Bring all 8 Snapdragon 8 Gen 3 cores online while preserving WALT
#    `core_ctl/enable=1` on Gold (cpu5) & Prime (cpu7) so Qualcomm's
#    `msm_performance.c` `core_ctl_notifier` stays registered & active.
# ---------------------------------------------------------------------------
for cpu in 0 1 2 3 4 5 6 7; do
    write_node "/sys/devices/system/cpu/cpu${cpu}/online" "1"
done

write_node "/sys/devices/system/cpu/cpu0/core_ctl/enable" "0"
write_node "/sys/devices/system/cpu/cpu2/core_ctl/enable" "0"
write_node "/sys/devices/system/cpu/cpu5/core_ctl/enable" "1"
write_node "/sys/devices/system/cpu/cpu7/core_ctl/enable" "1"

# ---------------------------------------------------------------------------
# 2. Disable Adreno 750 (`kgsl-3d0`) driver-internal thermal throttling
#    (active min/max pwrlevels & nap policy are managed per-profile by Fix 04)
# ---------------------------------------------------------------------------
KGSL="/sys/class/kgsl/kgsl-3d0"
if [ -d "$KGSL" ]; then
    GPU_MAX_HZ=$(read_first_int "${KGSL}/gpu_available_frequencies" "903000000")
    GPU_MAX_MHZ=$((GPU_MAX_HZ / 1000000))

    write_node "${KGSL}/throttling" "0"
    write_node "${KGSL}/thermal_pwrlevel" "0"
    write_node "${KGSL}/max_gpuclk" "$GPU_MAX_HZ"
    write_node "${KGSL}/max_clock_mhz" "$GPU_MAX_MHZ"
    write_node "${KGSL}/devfreq/max_freq" "$GPU_MAX_HZ"
fi

# ---------------------------------------------------------------------------
# 3. Lock OnePlus 12 BOE X1 LTPO DDIC to SA-120Hz + Fixed-TE at kernel level
# ---------------------------------------------------------------------------
write_node "/sys/kernel/oplus_display/adfr_config" "0x0"
write_node "/sys/kernel/oplus_display/min_fps" "120"

exit 0
