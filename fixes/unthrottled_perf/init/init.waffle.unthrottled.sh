#!/vendor/bin/sh
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Post-boot CPU / GPU / Display hardware unthrottler for OnePlus 12 (waffle / SM8650).
# Executed by `service vendor.waffle-unthrottled` in `u:r:vendor_qti_init_shell:s0`
# after `init.kernel.post_boot-pineapple_default_2_3_2_1.sh` completes.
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
# 1. Bring all 8 Snapdragon 8 Gen 3 cores online & disable WALT `core_ctl`
#    core-parking on Silver (0-1), Gold (2-4), Titanium (5-6), and Prime X4 (7)
# ---------------------------------------------------------------------------
for cpu in 0 1 2 3 4 5 6 7; do
    write_node "/sys/devices/system/cpu/cpu${cpu}/online" "1"
done

write_node "/sys/devices/system/cpu/cpu0/core_ctl/min_cpus" "2"
write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "2"
write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "1"

for policy_cpu in 0 2 5 7; do
    write_node "/sys/devices/system/cpu/cpu${policy_cpu}/core_ctl/enable" "0"
    write_node "/sys/devices/system/cpu/cpu${policy_cpu}/core_ctl/not_preferred" "0"
done

# ---------------------------------------------------------------------------
# 2. Unlock true hardware max frequencies on all 4 CPU clusters & WALT caps
#    Stock `init.kernel.post_boot-pineapple_default_2_3_2_1.sh` caps
#    `/proc/sys/walt/sched_fmax_cap` to `1804800 2707200 2707200 3187200` and
#    `/proc/sys/walt/sched_max_freq_partial_halt` to `1190400`.
#    Restore full silicon ceilings: 2.27 / 3.15 / 2.96 / 3.30 GHz.
# ---------------------------------------------------------------------------
FMAX_0=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy0/cpuinfo_max_freq" "2265600")
FMAX_2=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy2/cpuinfo_max_freq" "3148800")
FMAX_5=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy5/cpuinfo_max_freq" "2956800")
FMAX_7=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy7/cpuinfo_max_freq" "3302400")

write_node "/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq" "$FMAX_0"
write_node "/sys/devices/system/cpu/cpufreq/policy2/scaling_max_freq" "$FMAX_2"
write_node "/sys/devices/system/cpu/cpufreq/policy5/scaling_max_freq" "$FMAX_5"
write_node "/sys/devices/system/cpu/cpufreq/policy7/scaling_max_freq" "$FMAX_7"

write_node "/proc/sys/walt/sched_fmax_cap" "${FMAX_0} ${FMAX_2} ${FMAX_5} ${FMAX_7}"
write_node "/proc/sys/walt/sched_max_freq_partial_halt" "$FMAX_7"
write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0x0"

# ---------------------------------------------------------------------------
# 3. Unlock Adreno 750 GPU (`kgsl-3d0`) -- zero thermal powerlevel throttling
# ---------------------------------------------------------------------------
KGSL="/sys/class/kgsl/kgsl-3d0"
if [ -d "$KGSL" ]; then
    GPU_MAX_HZ=$(read_first_int "${KGSL}/gpu_available_frequencies" "903000000")
    GPU_MAX_MHZ=$((GPU_MAX_HZ / 1000000))

    # Disable KGSL driver-internal thermal frequency throttling
    write_node "${KGSL}/throttling" "0"
    write_node "${KGSL}/thermal_pwrlevel" "0"
    write_node "${KGSL}/max_pwrlevel" "0"
    write_node "${KGSL}/max_gpuclk" "$GPU_MAX_HZ"
    write_node "${KGSL}/max_clock_mhz" "$GPU_MAX_MHZ"
    write_node "${KGSL}/devfreq/max_freq" "$GPU_MAX_HZ"
fi

# ---------------------------------------------------------------------------
# 4. Lock OnePlus 12 BOE X1 LTPO DDIC to SA-120Hz + Fixed-TE at kernel level
# ---------------------------------------------------------------------------
write_node "/sys/kernel/oplus_display/adfr_config" "0x0"
write_node "/sys/kernel/oplus_display/min_fps" "120"

exit 0
