#!/vendor/bin/sh
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Sovereign SM8650 PureWALT 4-Profile Hardware Controller v3 (FINAL) for OnePlus 12 (waffle)
#
# STRICT DISPLAY GUARANTEE:
#   Display refresh rate (60Hz / 90Hz / 120Hz) and screen resolution (1080p / 1440p)
#   are NEVER overridden by any performance profile — they remain 100% controlled by
#   the user in Settings -> Display.
#
# Profiles:
#   0 = Power saving  (smooth daily UI at user's chosen Hz, CPU5..7 parked,
#                      1.34/1.38 GHz ultra-efficient CPU cap, 310 MHz Adreno 750 cap)
#   1 = Balanced      (cool daily PureWALT + full 3.30 GHz boost headroom, zero thermals)
#   2 = Performance   (all 8 cores active & unhalted, snappy PureWALT migration, fast bus)
#   3 = Gaming        (UNLEASHED 120 FPS HOT-DROP EDITION:
#                      - PureWALT energy-proportionate clocks so 3.30 GHz Cortex-X4 Prime
#                        carries main GameThread without capacity=1024 or uclamp inversions
#                      - All 8 cores unhalted (`min_partial_cpus=0`, `sched_fmax_cap` max)
#                      - Adreno 750 locked 629-903 MHz (`force_no_nap=1`, `bus_split=1`)
#                      - 4ms Bus DCVS `bwmon` window + 3.19 GHz LPDDR5X / LLCC / L3 boost
#                      - UFS 4.0 `clkscale_enable=0` + VM reclaim tuning for zero parachute hitch)
#

write_node() {
    if [ -e "$1" ] && [ -w "$1" ]; then
        echo "$2" > "$1" 2>/dev/null
    fi
}

read_first_int() {
    if [ -r "$1" ]; then
        set -- $(cat "$1" 2>/dev/null)
        if [ -n "$1" ]; then
            echo "$1"
            return
        fi
    fi
    echo "$2"
}

# Merge scaling_available_frequencies + scaling_boost_frequencies (when include_boost=1)
# On SM8650 qcom-cpufreq-hw, 3302400 kHz (3.30 GHz) has CPUFREQ_BOOST_FREQ set and only
# appears in scaling_boost_frequencies while scaling_available_frequencies stops at 3244800.
read_policy_opps() {
    pol_dir="$1"
    inc_boost="$2"
    opps=""
    if [ -r "${pol_dir}/scaling_available_frequencies" ]; then
        opps=$(cat "${pol_dir}/scaling_available_frequencies" 2>/dev/null)
    fi
    if [ "$inc_boost" = "1" ] && [ -r "${pol_dir}/scaling_boost_frequencies" ]; then
        boost_opps=$(cat "${pol_dir}/scaling_boost_frequencies" 2>/dev/null)
        opps="${opps} ${boost_opps}"
    fi
    echo "$opps"
}

pick_opp_ge_list() {
    opp_list="$1"
    target="$2"
    fallback="$3"
    best=""
    highest=""
    for f in $opp_list; do
        if [ -z "$highest" ] || [ "$f" -gt "$highest" ] 2>/dev/null; then
            highest="$f"
        fi
        if [ "$f" -ge "$target" ] 2>/dev/null; then
            if [ -z "$best" ] || [ "$f" -lt "$best" ] 2>/dev/null; then
                best="$f"
            fi
        fi
    done
    [ -n "$best" ] && { echo "$best"; return; }
    [ -n "$highest" ] && { echo "$highest"; return; }
    echo "$fallback"
}

pick_opp_le_list() {
    opp_list="$1"
    target="$2"
    fallback="$3"
    best=""
    lowest=""
    for f in $opp_list; do
        if [ -z "$lowest" ] || [ "$f" -lt "$lowest" ] 2>/dev/null; then
            lowest="$f"
        fi
        if [ "$f" -le "$target" ] 2>/dev/null; then
            if [ -z "$best" ] || [ "$f" -gt "$best" ] 2>/dev/null; then
                best="$f"
            fi
        fi
    done
    [ -n "$best" ] && { echo "$best"; return; }
    [ -n "$lowest" ] && { echo "$lowest"; return; }
    echo "$fallback"
}

pick_opp_ge_file() {
    if [ -r "$1" ]; then
        pick_opp_ge_list "$(cat "$1" 2>/dev/null)" "$2" "$3"
    else
        echo "$3"
    fi
}

resolve_mode() {
    sys_m=$(getprop sys.oplus.perf.effective)
    [ -z "$sys_m" ] && sys_m="1"
    hal_g=$(getprop vendor.oplus.perf.hal_game)
    hal_lp=$(getprop vendor.oplus.perf.hal_lowpower)

    if [ "$sys_m" = "3" ]; then
        echo "3"
    elif [ "$hal_g" = "1" ] && [ "$sys_m" != "0" ]; then
        echo "3"
    elif [ "$sys_m" = "2" ]; then
        echo "2"
    elif [ "$sys_m" = "0" ]; then
        echo "0"
    elif [ "$hal_lp" = "1" ]; then
        echo "0"
    else
        echo "1"
    fi
}

# Safely update WALT migration thresholds without ever violating `down <= up`
set_walt_migrate() {
    up_vals="$1"
    down_vals="$2"
    grp_up="$3"
    grp_down="$4"
    write_node "/proc/sys/walt/sched_downmigrate" "40 40 40"
    write_node "/proc/sys/walt/sched_group_downmigrate" "40"
    write_node "/proc/sys/walt/sched_upmigrate" "$up_vals"
    write_node "/proc/sys/walt/sched_group_upmigrate" "$grp_up"
    write_node "/proc/sys/walt/sched_downmigrate" "$down_vals"
    write_node "/proc/sys/walt/sched_group_downmigrate" "$grp_down"
}

set_walt_early_migrate() {
    e_up="$1"
    e_down="$2"
    write_node "/proc/sys/walt/sched_early_downmigrate" "400 400 400"
    write_node "/proc/sys/walt/sched_early_upmigrate" "$e_up"
    write_node "/proc/sys/walt/sched_early_downmigrate" "$e_down"
}

apply_policy_bounds() {
    pol="/sys/devices/system/cpu/cpufreq/policy$1"
    target_min="$2"
    target_max="$3"
    down_rl="$4"
    inc_boost="$5"
    hispeed_khz="$6"
    hispeed_ld="$7"
    rtg_khz="$8"
    [ ! -d "$pol" ] && return

    hw_min=$(read_first_int "${pol}/cpuinfo_min_freq" "556800")
    hw_max=$(read_first_int "${pol}/cpuinfo_max_freq" "3302400")
    opp_list=$(read_policy_opps "$pol" "$inc_boost")
    valid_min=$(pick_opp_ge_list "$opp_list" "$target_min" "$hw_min")
    valid_max=$(pick_opp_le_list "$opp_list" "$target_max" "$hw_max")
    [ "$valid_min" -gt "$valid_max" ] 2>/dev/null && valid_min="$valid_max"

    # Widen to full hardware ceiling first so min <= max invariant always holds
    write_node "${pol}/scaling_max_freq" "$hw_max"
    write_node "${pol}/scaling_min_freq" "$hw_min"
    write_node "${pol}/scaling_min_freq" "$valid_min"
    write_node "${pol}/scaling_max_freq" "$valid_max"

    write_node "${pol}/walt/up_rate_limit_us" "0"
    write_node "${pol}/walt/down_rate_limit_us" "$down_rl"
    write_node "${pol}/walt/adaptive_low_freq" "0"
    write_node "${pol}/walt/adaptive_high_freq" "0"
    if [ -n "$hispeed_khz" ]; then
        valid_hs=$(pick_opp_ge_list "$opp_list" "$hispeed_khz" "$hispeed_khz")
        write_node "${pol}/walt/hispeed_freq" "$valid_hs"
    fi
    if [ -n "$hispeed_ld" ]; then
        write_node "${pol}/walt/hispeed_load" "$hispeed_ld"
    fi
    if [ -n "$rtg_khz" ]; then
        valid_rtg=$(pick_opp_ge_list "$opp_list" "$rtg_khz" "$rtg_khz")
        write_node "${pol}/walt/rtg_boost_freq" "$valid_rtg"
    fi
}

# Keep all non-DDR thermal zones & cooling devices permanently unthrottled
ensure_zero_thermal_throttle() {
    for tz in /sys/class/thermal/thermal_zone*; do
        [ ! -r "${tz}/type" ] && continue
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
}

# Pin the screen-recorder / capture pipeline to the little cluster at lowest priority so
# its VENC + display-capture load stops stealing DDR/LLCC bandwidth and big-core time from
# the game. Best-effort: only acts while a recorder process is actually running. This is the
# single biggest fix for the "118 -> 102 -> 98 fps while recording" symptom — the recorder
# shares the same memory bus and compute as BGMI, so isolating it recovers most of the loss.
isolate_recorder() {
    for pid in $(ps -e -o PID,NAME 2>/dev/null | grep -iE "screenrecord|recorder|screen_recorder|capture|venc|lineageos" | awk '{print $1}'); do
        [ -z "$pid" ] && continue
        if [ -w "/dev/cpuset/background/tasks" ]; then
            echo "$pid" > /dev/cpuset/background/tasks 2>/dev/null
        fi
        renice -n 19 -p "$pid" 2>/dev/null
        ionice -c 3 -p "$pid" 2>/dev/null
    done
}

apply_profile() {
    MODE="$1"

    P0_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy0/cpuinfo_max_freq" "2265600")
    P2_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy2/cpuinfo_max_freq" "3148800")
    P5_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy5/cpuinfo_max_freq" "2956800")
    P7_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy7/cpuinfo_max_freq" "3302400")

    # iPhone-style sustained envelope: hold FULL hardware clocks so fps never drops
    # under heat. Heat rises, brightness dims, performance does NOT. The old 5%-below-
    # max cap traded fps for a heat saving that never materialized on this device (the
    # user still reported heat >> smoothness), so we run the true ceiling and let the
    # raised thermal thresholds (135-155C silicon / 120-150C skin from WaffleThermal
    # + unthrottled_perf) absorb the heat. Drop to Performance profile if it runs hot.
    S0_MAX=$P0_MAX
    S2_MAX=$P2_MAX
    S5_MAX=$P5_MAX
    S7_MAX=$P7_MAX

    KGSL="/sys/class/kgsl/kgsl-3d0"
    NUM_PWR=$(read_first_int "${KGSL}/num_pwrlevels" "12")
    LOWEST_PWR=$((NUM_PWR - 1))
    [ "$LOWEST_PWR" -lt 0 ] && LOWEST_PWR=0

    BUS="/sys/devices/system/cpu/bus_dcvs"
    UFS="/sys/devices/platform/soc/1d84000.ufshc"

    # Bring all 8 CPUs online at hotplug layer; core_ctl manages cluster active/paused state
    for cpu in 0 1 2 3 4 5 6 7; do
        write_node "/sys/devices/system/cpu/cpu${cpu}/online" "1"
    done

    write_node "/sys/devices/system/cpu/cpu0/core_ctl/enable" "0"
    write_node "/sys/devices/system/cpu/cpu2/core_ctl/enable" "0"
    write_node "/sys/devices/system/cpu/cpu5/core_ctl/enable" "1"
    write_node "/sys/devices/system/cpu/cpu7/core_ctl/enable" "1"

    ensure_zero_thermal_throttle

    case "$MODE" in
        0)
            # ---------------- 0: POWER SAVING ----------------
            # Smooth daily UI at user's chosen refresh rate (60/90/120Hz NEVER overridden),
            # CPU5..7 parked, 1.34/1.38 GHz ultra-efficient CPU cap, 310 MHz Adreno 750 cap.
            write_node "/sys/devices/system/cpu/cpufreq/boost" "0"

            write_node "/sys/devices/system/cpu/cpu2/core_ctl/max_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/not_preferred" "0 0 1"

            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/max_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/not_preferred" "1 1"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "25"

            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/max_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/not_preferred" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "25"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "96"
            write_node "/proc/sys/walt/sched_sbt_enable" "1"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "1190400"
            write_node "/proc/sys/walt/sched_fmax_cap" "1344000 1382400 1190400 1209600"
            write_node "/proc/sys/walt/sched_pipeline_cpus" "28"
            write_node "/proc/sys/walt/sched_walt_rotate_big_tasks" "0"
            write_node "/proc/sys/walt/sched_coloc_busy_hyst_cpu_busy_pct" "25 25 25 25 25 25 25 100"
            write_node "/proc/sys/walt/sched_util_busy_hysteresis_enable_cpus" "0"
            write_node "/proc/sys/walt/sched_heavy_nr" "5"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "450"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1075200 0 0 0 0 0 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "40"
            set_walt_migrate "98 98 99" "90 90 92" "95" "85"
            set_walt_early_migrate "1858 1250 1250" "1400 950 950"

            apply_policy_bounds 0 556800 1344000 0 0 1075200 90 1075200
            apply_policy_bounds 2 614400 1382400 0 0 1152000 90 1152000
            apply_policy_bounds 5 499200 1190400 0 0 960000 95 0
            apply_policy_bounds 7 672000 1209600 0 0 1017600 95 0

            if [ -d "$KGSL" ]; then
                PS_MAX_PWR=10
                [ "$PS_MAX_PWR" -gt "$LOWEST_PWR" ] && PS_MAX_PWR="$LOWEST_PWR"
                write_node "${KGSL}/force_rail_on" "0"
                write_node "${KGSL}/force_clk_on" "0"
                write_node "${KGSL}/force_bus_on" "0"
                write_node "${KGSL}/force_no_nap" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/max_pwrlevel" "$PS_MAX_PWR"
                write_node "${KGSL}/bus_split" "1"
                write_node "${KGSL}/idle_timer" "50"
            fi

            for dev in "$BUS"/*; do
                [ -r "$dev/hw_min_freq" ] && write_node "$dev/boost_freq" "$(cat "$dev/hw_min_freq" 2>/dev/null)"
            done
            for bw in "$BUS"/UBWCP/*bwmon-ubwcp "$BUS"/LLCC/*bwmon-llcc "$BUS"/DDR/*bwmon-ddr; do
                write_node "$bw/window_ms" "50"
            done
            for dp in "$BUS"/DDR/*prime; do
                write_node "$dp/freq_scale_floor_mhz" "1017"
            done

            write_node "${UFS}/clkscale_enable" "1"
            write_node "${UFS}/clkgate_enable" "1"
            for blk in /sys/block/sda /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${blk}/queue/read_ahead_kb" "256"
            done
            write_node "/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled" "N"
            ;;

        2)
            # ---------------- 2: PERFORMANCE ----------------
            # All 8 cores unhalted & active, PureWALT energy-proportionate scaling,
            # full 3.30 GHz Cortex-X4 Prime, rapid 8ms Bus DCVS ramp.
            write_node "/sys/devices/system/cpu/cpufreq/boost" "1"

            write_node "/sys/devices/system/cpu/cpu2/core_ctl/max_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/not_preferred" "0 0 0"

            write_node "/sys/devices/system/cpu/cpu5/core_ctl/max_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/not_preferred" "0 0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "1000"

            write_node "/sys/devices/system/cpu/cpu7/core_ctl/max_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/not_preferred" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "1000"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0"
            write_node "/proc/sys/walt/sched_sbt_enable" "0"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "${P7_MAX}"
            write_node "/proc/sys/walt/sched_fmax_cap" "${P0_MAX} ${P2_MAX} ${P5_MAX} ${P7_MAX}"
            write_node "/proc/sys/walt/sched_pipeline_cpus" "252"
            write_node "/proc/sys/walt/sched_walt_rotate_big_tasks" "1"
            write_node "/proc/sys/walt/sched_coloc_busy_hyst_cpu_busy_pct" "10 10 10 10 10 10 10 0"
            write_node "/proc/sys/walt/sched_util_busy_hysteresis_enable_cpus" "255"
            write_node "/proc/sys/walt/sched_util_busy_hyst_cpu_util" "12 12 12 12 12 12 12 8"
            write_node "/proc/sys/walt/sched_heavy_nr" "0"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "280"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1344000 0 1728000 0 0 1651200 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "60"
            set_walt_migrate "85 85 86" "70 70 72" "85" "70"
            set_walt_early_migrate "1400 950 950" "1100 760 760"

            apply_policy_bounds 0 672000 "$P0_MAX" 2000 1 1344000 82 1248000
            apply_policy_bounds 2 844800 "$P2_MAX" 4000 1 1881600 80 1651200
            apply_policy_bounds 5 768000 "$P5_MAX" 4000 1 1766400 80 1536000
            apply_policy_bounds 7 1190400 "$P7_MAX" 8000 1 2592000 72 2188800

            if [ -d "$KGSL" ]; then
                PERF_MIN_PWR=8
                [ "$PERF_MIN_PWR" -gt "$LOWEST_PWR" ] && PERF_MIN_PWR="$LOWEST_PWR"
                write_node "${KGSL}/throttling" "0"
                write_node "${KGSL}/thermal_pwrlevel" "0"
                write_node "${KGSL}/max_pwrlevel" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/min_pwrlevel" "$PERF_MIN_PWR"
                write_node "${KGSL}/force_no_nap" "0"
                write_node "${KGSL}/force_rail_on" "0"
                write_node "${KGSL}/force_clk_on" "0"
                write_node "${KGSL}/force_bus_on" "0"
                write_node "${KGSL}/bus_split" "1"
                write_node "${KGSL}/idle_timer" "120"
            fi

            if [ -r "$BUS/LLCC/available_frequencies" ]; then
                LLCC_PERF=$(pick_opp_ge_file "$BUS/LLCC/available_frequencies" "806400" "806400")
                write_node "$BUS/LLCC/boost_freq" "$LLCC_PERF"
            fi
            if [ -r "$BUS/L3/available_frequencies" ]; then
                L3_PERF=$(pick_opp_ge_file "$BUS/L3/available_frequencies" "1420800" "1420800")
                write_node "$BUS/L3/boost_freq" "$L3_PERF"
            fi
            if [ -r "$BUS/DDR/available_frequencies" ]; then
                DDR_PERF=$(pick_opp_ge_file "$BUS/DDR/available_frequencies" "1555200" "1555200")
                write_node "$BUS/DDR/boost_freq" "$DDR_PERF"
            fi
            for bw in "$BUS"/UBWCP/*bwmon-ubwcp "$BUS"/LLCC/*bwmon-llcc "$BUS"/DDR/*bwmon-ddr; do
                write_node "$bw/window_ms" "8"
            done
            for dp in "$BUS"/DDR/*prime; do
                write_node "$dp/freq_scale_floor_mhz" "2092"
            done

            write_node "${UFS}/clkscale_enable" "0"
            write_node "${UFS}/clkgate_enable" "1"
            for blk in /sys/block/sda /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${blk}/queue/read_ahead_kb" "512"
            done
            write_node "/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled" "N"
            ;;

        3)
            # ---------------- 3: GAMING (UNLEASHED 120 FPS HOT-DROP EDITION) ----------------
            # Engineered specifically from 5-way RedFox Prism telemetry + SM8650 WALT C audit:
            #   1. All 8 cores online, active, and un-partially-halted (`min_partial_cpus=0`,
            #      `cpu5/not_preferred="1 1"` so Gold `2-4` is preferred before Titanium `5-6`,
            #      and `cpu7/not_preferred="0"` so Cortex-X4 Prime `7` is 100% open to top-app).
            #   2. PureWALT energy-proportionate floors (`672 / 960 / 845 / 1709 MHz`) +
            #      graduated `hispeed_freq` (`1.34 / 1.96 / 1.84 / 2.88 GHz`) prevent Gold from
            #      faking `arch_scale_freq_capacity == 1024`, routing BGMI's main `GameThread`
            #      straight onto 3.30 GHz Cortex-X4 Prime while allowing ALL 8 cores to burst
            #      simultaneously to `2.27 / 3.15 / 2.96 / 3.30 GHz` in 40-player hot-drops!
            #   3. Adreno 750 locked 629-903 MHz (`force_no_nap=1`, `force_clk_on=1`,
            #      `force_bus_on=1`, `force_rail_on=1`), 4ms Bus DCVS `bwmon` window,
            #      3.19 GHz LPDDR5X boost, UFS 4.0 Gear-5 clock lock (`clkscale_enable=0`),
            #      and proactive `kswapd` VM tuning for zero asset-decompression hitches.
            write_node "/sys/devices/system/cpu/cpufreq/boost" "1"

            write_node "/sys/devices/system/cpu/cpu2/core_ctl/max_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/not_preferred" "0 0 0"

            write_node "/sys/devices/system/cpu/cpu5/core_ctl/max_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/not_preferred" "1 1"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "60000"

            write_node "/sys/devices/system/cpu/cpu7/core_ctl/max_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/not_preferred" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "60000"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0"
            write_node "/proc/sys/walt/sched_sbt_enable" "0"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "${P7_MAX}"
            write_node "/proc/sys/walt/sched_fmax_cap" "${P0_MAX} ${P2_MAX} ${P5_MAX} ${P7_MAX}"
            write_node "/proc/sys/walt/sched_pipeline_cpus" "252"
            # GOAT: stop rotating the single heavy game thread across big cores (keeps the
            # BGMI main/render thread pinned, kills migration jitter), hold it on the big/prime
            # cluster with a raised downmigrate floor, and fire a stronger input boost so touch
            # + first frames never stall.
            write_node "/proc/sys/walt/sched_walt_rotate_big_tasks" "0"
            write_node "/proc/sys/walt/sched_coloc_busy_hyst_cpu_busy_pct" "10 10 10 10 10 10 10 0"
            write_node "/proc/sys/walt/sched_util_busy_hysteresis_enable_cpus" "255"
            write_node "/proc/sys/walt/sched_util_busy_hyst_cpu_util" "10 10 10 10 10 10 10 5"
            write_node "/proc/sys/walt/sched_heavy_nr" "0"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "230"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1536000 0 2016000 0 0 1900800 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "50"
            set_walt_migrate "80 80 82" "78 78 80" "80" "78"
            set_walt_early_migrate "1150 820 820" "900 650 650"

            apply_policy_bounds 0 672000  "$S0_MAX" 4000  1 1344000 85 1248000
            apply_policy_bounds 2 960000  "$S2_MAX" 8000  1 1958400 78 1728000
            apply_policy_bounds 5 844800  "$S5_MAX" 8000  1 1843200 80 1651200
            apply_policy_bounds 7 1708800 "$S7_MAX" 16000 1 2880000 65 2400000

            if [ -d "$KGSL" ]; then
                # pwrlevel 5 = 629 MHz locked gaming floor -> 0 = 903 MHz Turbo, zero nap/throttling
                # SUSTAINED-ENVELOPE GPU floor (iPhone-style): hold Adreno 750 at a high
                # pwrlevel 2 floor (~700-800 MHz) so BGMI's 120 fps never dips, while
                # max_pwrlevel=0 still lets it BOOST to ~903 MHz in heavy scenes. We do NOT
                # pin min_pwrlevel=0 (constant 903 MHz) -- that just cooks the silicon for
                # ~0 fps gain and is exactly why v13.2-1 ran hot with a poor fps:heat ratio.
                GAME_MIN_PWR=1
                [ "$GAME_MIN_PWR" -gt "$LOWEST_PWR" ] && GAME_MIN_PWR="$LOWEST_PWR"
                write_node "${KGSL}/throttling" "0"
                write_node "${KGSL}/thermal_pwrlevel" "0"
                write_node "${KGSL}/max_pwrlevel" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/min_pwrlevel" "$GAME_MIN_PWR"
                write_node "${KGSL}/force_no_nap" "1"
                write_node "${KGSL}/force_rail_on" "1"
                write_node "${KGSL}/force_clk_on" "1"
                write_node "${KGSL}/force_bus_on" "1"
                write_node "${KGSL}/bus_split" "1"
                write_node "${KGSL}/idle_timer" "10000"
            fi

            if [ -r "$BUS/LLCC/available_frequencies" ]; then
                LLCC_GAME=$(pick_opp_ge_file "$BUS/LLCC/available_frequencies" "1066000" "1066000")
                write_node "$BUS/LLCC/boost_freq" "$LLCC_GAME"
            fi
            if [ -r "$BUS/L3/available_frequencies" ]; then
                L3_GAME=$(pick_opp_ge_file "$BUS/L3/available_frequencies" "1804800" "1804800")
                write_node "$BUS/L3/boost_freq" "$L3_GAME"
            fi
            if [ -r "$BUS/DDR/available_frequencies" ]; then
                DDR_GAME=$(pick_opp_ge_file "$BUS/DDR/available_frequencies" "3187200" "2092000")
                write_node "$BUS/DDR/boost_freq" "$DDR_GAME"
            fi
            for bw in "$BUS"/UBWCP/*bwmon-ubwcp "$BUS"/LLCC/*bwmon-llcc "$BUS"/DDR/*bwmon-ddr; do
                write_node "$bw/window_ms" "4"
            done
            for dp in "$BUS"/DDR/*prime; do
                write_node "$dp/freq_scale_floor_mhz" "3187"
            done

            # Lock UFS 4.0 Gear-5 clocks & WriteBooster for zero hot-drop asset streaming stalls
            write_node "${UFS}/clkscale_enable" "0"
            write_node "${UFS}/clkgate_enable" "0"
            write_node "${UFS}/wb_on" "1"
            for blk in /sys/block/sda /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${blk}/queue/read_ahead_kb" "512"
                write_node "${blk}/queue/nr_requests" "256"
                write_node "${blk}/queue/iostats" "0"
            done
            # ---- PILLAR 2: Oplus touch long-run stability (defeat thermal touch throttle) ----
            # Oplus Game Touch feels great at first but the thermal HAL flips the
            # game-switch / drops the report-rate under sustained load -- that is the
            # long-session touch-latency + frame-time regression. Re-assert max touch
            # response + defeat the thermal touch throttle, and keep a watchdog alive
            # so it stays locked through a whole BGMI match (iPhone-style: heat never
            # degrades input).
            touch_guard() {
                # Oplus touch HAL node IDs (hardware_oplus TouchController.kt):
                #   GAME_SWITCH=26, REPORT_RATE=182 -> underlying driver sysfs (guarded):
                for n in \
                    /sys/devices/platform/soc/*/touchpanel/game_switch \
                    /sys/devices/platform/soc/*/touchpanel/report_rate \
                    /sys/devices/platform/soc/*/touchpanel/oplus_game_switch \
                    /sys/devices/platform/soc/*/touchpanel/tp_game_switch \
                    /sys/devices/virtual/input/*/game_switch ; do
                    write_node "$n" "1"
                done
                # disable thermal touch / report-rate throttle if the driver exposes it
                for t in \
                    /sys/devices/platform/soc/*/touchpanel/thermal_limit \
                    /sys/devices/platform/soc/*/touchpanel/tp_thermal_limit \
                    /sys/devices/platform/soc/*/touchpanel/report_rate_limit ; do
                    write_node "$t" "0"
                done
                # keep WALT input boost strong + sustained (don't let it decay mid-match)
                write_node "/proc/sys/walt/input_boost/input_boost_freq" "1536000 0 2016000 0 0 1900800 0 0"
                write_node "/proc/sys/walt/input_boost/input_boost_ms" "50"
            }
            # ---- PILLAR 3: gyro tuning toward iOS-level responsiveness ----------
            # Raise gyro/accel ODR + cut latency if the sensor driver exposes the knobs
            # (guarded: silent no-op if a given node is absent on this device).
            gyro_guard() {
                for g in \
                    /sys/bus/iio/devices/*/in_anglvel_sampling_frequency \
                    /sys/bus/iio/devices/*/in_accel_sampling_frequency \
                    /sys/devices/platform/soc/*/gyro*/sampling_frequency \
                    /sys/devices/platform/soc/*/gyroscope*/sampling_frequency ; do
                    write_node "$g" "1000"
                done
            }
            touch_guard
            gyro_guard
            # watchdog: re-assert every 5s so a long hot session can't regress touch/gyro
            ( while true; do touch_guard; gyro_guard; isolate_recorder; sleep 5; done ) &

            isolate_recorder
            write_node "/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled" "N"
            ;;

        *)
            # ---------------- 1: BALANCED (DEFAULT DAILY DRIVER) ----------------
            # Silky-smooth 120Hz daily UI (or user's chosen Hz), PureWALT scheduling,
            # full 3.30 GHz boost headroom, zero thermal throttling.
            write_node "/sys/devices/system/cpu/cpufreq/boost" "1"

            write_node "/sys/devices/system/cpu/cpu2/core_ctl/max_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/not_preferred" "0 0 0"

            write_node "/sys/devices/system/cpu/cpu5/core_ctl/max_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_partial_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/not_preferred" "1 1"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "100"

            write_node "/sys/devices/system/cpu/cpu7/core_ctl/max_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_partial_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/not_preferred" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "100"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "96"
            write_node "/proc/sys/walt/sched_sbt_enable" "1"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "${P7_MAX}"
            write_node "/proc/sys/walt/sched_fmax_cap" "${P0_MAX} ${P2_MAX} ${P5_MAX} ${P7_MAX}"
            write_node "/proc/sys/walt/sched_pipeline_cpus" "28"
            write_node "/proc/sys/walt/sched_walt_rotate_big_tasks" "1"
            write_node "/proc/sys/walt/sched_coloc_busy_hyst_cpu_busy_pct" "10 10 10 10 10 10 10 30"
            write_node "/proc/sys/walt/sched_util_busy_hysteresis_enable_cpus" "255"
            write_node "/proc/sys/walt/sched_util_busy_hyst_cpu_util" "15 15 15 15 15 15 15 15"
            write_node "/proc/sys/walt/sched_heavy_nr" "0"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "325"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1248000 0 1536000 0 0 0 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "60"
            set_walt_migrate "92 92 92" "80 80 80" "90" "78"
            set_walt_early_migrate "1650 1077 1077" "1250 850 850"

            apply_policy_bounds 0 556800 "$P0_MAX" 0 1 1248000 85 1152000
            apply_policy_bounds 2 614400 "$P2_MAX" 0 1 1728000 85 1536000
            apply_policy_bounds 5 499200 "$P5_MAX" 0 1 1651200 85 1420800
            apply_policy_bounds 7 672000 "$P7_MAX" 2000 1 2188800 80 1958400

            if [ -d "$KGSL" ]; then
                write_node "${KGSL}/throttling" "0"
                write_node "${KGSL}/thermal_pwrlevel" "0"
                write_node "${KGSL}/force_rail_on" "0"
                write_node "${KGSL}/force_clk_on" "0"
                write_node "${KGSL}/force_bus_on" "0"
                write_node "${KGSL}/force_no_nap" "0"
                write_node "${KGSL}/max_pwrlevel" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/bus_split" "1"
                write_node "${KGSL}/idle_timer" "80"
            fi

            for dev in "$BUS"/*; do
                [ -r "$dev/hw_min_freq" ] && write_node "$dev/boost_freq" "$(cat "$dev/hw_min_freq" 2>/dev/null)"
            done
            for bw in "$BUS"/UBWCP/*bwmon-ubwcp "$BUS"/LLCC/*bwmon-llcc "$BUS"/DDR/*bwmon-ddr; do
                write_node "$bw/window_ms" "20"
            done
            for dp in "$BUS"/DDR/*prime; do
                write_node "$dp/freq_scale_floor_mhz" "1555"
            done

            write_node "${UFS}/clkscale_enable" "1"
            write_node "${UFS}/clkgate_enable" "1"
            for blk in /sys/block/sda /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${blk}/queue/read_ahead_kb" "512"
                write_node "${blk}/queue/iostats" "1"
            done
            write_node "/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled" "N"
            ;;
    esac

    setprop vendor.oplus.perf.applied "$MODE"
}

# Re-check loop ensures rapid back-to-back Quick Settings taps never miss the final state
APPLIED=""
while true; do
    TARGET=$(resolve_mode)
    if [ "$TARGET" = "$APPLIED" ]; then
        break
    fi
    apply_profile "$TARGET"
    APPLIED="$TARGET"
done

exit 0
