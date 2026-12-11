#!/vendor/bin/sh
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Post-boot zero-thermal & GPU unthrottler for OnePlus 12 (waffle / SM8650).
# Executed by `service vendor.waffle-unthrottled` in `u:r:vendor_qti_init_shell:s0`
# after `init.kernel.post_boot-pineapple_default_2_3_2_1.sh` completes.
# Dynamic CPU / WALT / core_ctl / GPU / Bus / UFS / VM profile tuning is managed by
# Fix 04 (`init.waffle.perf.sh`), and display refresh rate / resolution remain
# 100% controlled by the user in Settings -> Display.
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
# 1. Bring all 8 Snapdragon 8 Gen 3 cores online at hotplug layer
# ---------------------------------------------------------------------------
for cpu in 0 1 2 3 4 5 6 7; do
    write_node "/sys/devices/system/cpu/cpu${cpu}/online" "1"
done

write_node "/sys/devices/system/cpu/cpu0/core_ctl/enable" "0"
write_node "/sys/devices/system/cpu/cpu2/core_ctl/enable" "0"
write_node "/sys/devices/system/cpu/cpu5/core_ctl/enable" "1"
write_node "/sys/devices/system/cpu/cpu7/core_ctl/enable" "1"

# ---------------------------------------------------------------------------
# 2. Disable all writable sysfs thermal zones and force all non-DDR cooling
#    devices to state 0 (keep `ddr*` untouched so LPDDR5X DRAM refresh floor
#    remains active at high temperature).
# ---------------------------------------------------------------------------
for tz in /sys/class/thermal/thermal_zone*; do
    [ ! -d "$tz" ] && continue
    tz_type=$(cat "${tz}/type" 2>/dev/null)
    case "$tz_type" in
        ddr*)
            ;;
        *)
            write_node "${tz}/mode" "disabled"
            ;;
    esac
done

for cdev in /sys/class/thermal/cooling_device*; do
    [ ! -r "${cdev}/type" ] && continue
    cdev_type=$(cat "${cdev}/type" 2>/dev/null)
    case "$cdev_type" in
        ddr*)
            ;;
        *)
            write_node "${cdev}/cur_state" "0"
            ;;
    esac
done

# ---------------------------------------------------------------------------
# 3. Disable Adreno 750 (`kgsl-3d0`) driver-internal thermal throttling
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

exit 0
