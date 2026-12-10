#!/vendor/bin/sh
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Sovereign SM8650 WALT 4-Profile Hardware Controller v2 for OnePlus 12 (waffle)
# NOTE: Display refresh rate (60/90/120Hz) and resolution (1080p/1440p) are NEVER
# modified by any profile — they remain 100% controlled by the user in Settings.
#
# Profiles:
#   0 = Power saving  (smooth daily UI at user's chosen Hz, CPU5..7 parked,
#                      1.34/1.38 GHz ultra-efficient CPU cap, 310 MHz Adreno 750 cap)
#   1 = Balanced      (cool daily stock WALT + full 3.30 GHz boost headroom)
#   2 = Performance   (full 3.30 GHz Prime + Gold/Prime preferred + fast bus ramp)
#   3 = Gaming        (UNLEASHED GOAT 120 FPS: locked 2.40-3.30 GHz Cortex-X4 Prime,
#                      CPU2..7 WALT pipeline=252, 25ms frame clock hold, 629-903 MHz
#                      Adreno 750 unthrottled, max LPDDR5X/LLCC/L3 & UFS 4.0,
#                      <20% socd/bcl battery throttles disabled)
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

apply_policy_bounds() {
    pol="/sys/devices/system/cpu/cpufreq/policy$1"
    target_min="$2"
    target_max="$3"
    down_rl="$4"
    inc_boost="$5"
    hispeed_khz="$6"
    hispeed_ld="$7"
    [ ! -d "$pol" ] && return

    hw_min=$(read_first_int "${pol}/cpuinfo_min_freq" "556800")
    hw_max=$(read_first_int "${pol}/cpuinfo_max_freq" "3302400")
    opp_list=$(read_policy_opps "$pol" "$inc_boost")
    valid_min=$(pick_opp_ge_list "$opp_list" "$target_min" "$hw_min")
    valid_max=$(pick_opp_le_list "$opp_list" "$target_max" "$hw_max")
    [ "$valid_min" -gt "$valid_max" ] 2>/dev/null && valid_min="$valid_max"

    # Widen to full hardware ceiling (including boost OPPs) first so min <= max always holds
    write_node "${pol}/scaling_max_freq" "$hw_max"
    write_node "${pol}/scaling_min_freq" "$hw_min"
    write_node "${pol}/scaling_min_freq" "$valid_min"
    write_node "${pol}/scaling_max_freq" "$valid_max"

    write_node "${pol}/walt/up_rate_limit_us" "0"
    write_node "${pol}/walt/down_rate_limit_us" "$down_rl"
    if [ -n "$hispeed_khz" ]; then
        valid_hs=$(pick_opp_ge_list "$opp_list" "$hispeed_khz" "$hispeed_khz")
        write_node "${pol}/walt/hispeed_freq" "$valid_hs"
    fi
    if [ -n "$hispeed_ld" ]; then
        write_node "${pol}/walt/hispeed_load" "$hispeed_ld"
    fi
}

# Toggle low-battery (<20% socd / bcl) throttling without ever touching
# hardware emergency silicon reset protection (108-125C CPU/GPU/SoC safety zones).
set_lowbatt_throttle_disabled() {
    disable_flag="$1"
    target_mode="enabled"
    [ "$disable_flag" = "1" ] && target_mode="disabled"

    for tz in /sys/class/thermal/thermal_zone*; do
        [ ! -r "${tz}/type" ] && continue
        tz_type=$(cat "${tz}/type" 2>/dev/null)
        case "$tz_type" in
            socd|pm8550b-bcl-lvl0|pm8550-bcl-lvl0|pm8550b-bcl-lvl1|pm8550-bcl-lvl1)
                write_node "${tz}/mode" "$target_mode"
                ;;
        esac
    done

    if [ "$disable_flag" = "1" ]; then
        for cdev in /sys/class/thermal/cooling_device*; do
            [ ! -r "${cdev}/type" ] && continue
            cdev_type=$(cat "${cdev}/type" 2>/dev/null)
            case "$cdev_type" in
                cpufreq-cpu*|msm_gpu|cpu*_pause|ddr*)
                    write_node "${cdev}/cur_state" "0"
                    ;;
            esac
        done
    fi
}

apply_profile() {
    MODE="$1"

    P0_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy0/cpuinfo_max_freq" "2265600")
    P2_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy2/cpuinfo_max_freq" "3148800")
    P5_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy5/cpuinfo_max_freq" "2956800")
    P7_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy7/cpuinfo_max_freq" "3302400")

    KGSL="/sys/class/kgsl/kgsl-3d0"
    NUM_PWR=$(read_first_int "${KGSL}/num_pwrlevels" "12")
    LOWEST_PWR=$((NUM_PWR - 1))
    [ "$LOWEST_PWR" -lt 0 ] && LOWEST_PWR=0

    BUS="/sys/devices/system/cpu/bus_dcvs"
    UFS_CLK="/sys/devices/platform/soc/1d84000.ufshc/clkscale_enable"

    # Ensure all 8 CPUs are online at Linux hotplug layer; core_ctl handles cluster pause
    for cpu in 0 1 2 3 4 5 6 7; do
        write_node "/sys/devices/system/cpu/cpu${cpu}/online" "1"
    done

    # Keep core_ctl enabled on cpu5 & cpu7 across all modes for msm_performance notifier
    write_node "/sys/devices/system/cpu/cpu0/core_ctl/enable" "0"
    write_node "/sys/devices/system/cpu/cpu2/core_ctl/enable" "0"
    write_node "/sys/devices/system/cpu/cpu5/core_ctl/enable" "1"
    write_node "/sys/devices/system/cpu/cpu7/core_ctl/enable" "1"

    case "$MODE" in
        0)
            # ---------------- 0: POWER SAVING (Smooth UI + Strong Battery Backup) ----------------
            # Keeps CPU0..1 + CPU2..4 active at ultra-efficient low-voltage clocks so UI stays
            # silky smooth at any user-selected refresh rate (60/90/120Hz), while parking
            # power-hungry CPU5..6 & Prime CPU7 and capping Adreno 750 at 310 MHz.
            write_node "/sys/devices/system/cpu/cpufreq/boost" "0"
            set_lowbatt_throttle_disabled "0"

            write_node "/sys/devices/system/cpu/cpu2/core_ctl/max_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/not_preferred" "0 0 0"

            write_node "/sys/devices/system/cpu/cpu5/core_ctl/not_preferred" "1 1"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/max_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "30"

            write_node "/sys/devices/system/cpu/cpu7/core_ctl/not_preferred" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/max_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "30"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0xE0"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "1190400"
            write_node "/proc/sys/walt/sched_fmax_cap" "1344000 1382400 1036800 1075200"
            write_node "/proc/sys/walt/sched_pipeline_cpus" "0"
            write_node "/proc/sys/walt/sched_coloc_busy_hyst_cpu_busy_pct" "10 10 10 10 10 10 10 100"
            write_node "/proc/sys/walt/sched_util_busy_hysteresis_enable_cpus" "0"
            write_node "/proc/sys/walt/sched_heavy_nr" "2"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "360"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1113600 0 0 0 0 0 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "40"
            set_walt_migrate "96 98 99" "88 92 95" "96" "88"

            apply_policy_bounds 0 556800 1344000 0 0 1113600 90
            apply_policy_bounds 2 614400 1382400 0 0 1075200 90
            apply_policy_bounds 5 499200 1036800 0 0 844800 95
            apply_policy_bounds 7 672000 1075200 0 0 902400 95

            if [ -d "$KGSL" ]; then
                # pwrlevel 10 = 310 MHz ceiling (uses 231 & 310 MHz): effortless 120Hz 2D Skia UI,
                # huge GPU wattage reduction in 3D games!
                PS_MAX_PWR=10
                [ "$PS_MAX_PWR" -gt "$LOWEST_PWR" ] && PS_MAX_PWR="$LOWEST_PWR"
                write_node "${KGSL}/force_rail_on" "0"
                write_node "${KGSL}/force_clk_on" "0"
                write_node "${KGSL}/force_bus_on" "0"
                write_node "${KGSL}/force_no_nap" "0"
                write_node "${KGSL}/max_pwrlevel" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/max_pwrlevel" "$PS_MAX_PWR"
                write_node "${KGSL}/bus_split" "1"
                write_node "${KGSL}/idle_timer" "50"
            fi

            for dev in "$BUS"/*; do
                [ -r "$dev/hw_min_freq" ] && write_node "$dev/boost_freq" "$(cat "$dev/hw_min_freq" 2>/dev/null)"
            done
            for bw in "$BUS"/UBWCP/*bwmon-ubwcp "$BUS"/LLCC/*bwmon-llcc "$BUS"/DDR/*bwmon-ddr; do
                write_node "$bw/window_ms" "60"
            done
            for dp in "$BUS"/DDR/*prime; do
                write_node "$dp/freq_scale_floor_mhz" "800"
            done

            write_node "$UFS_CLK" "1"
            for dm in /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${dm}/queue/read_ahead_kb" "128"
            done
            write_node "/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled" "N"
            ;;

        2)
            # ---------------- 2: PERFORMANCE (Full 3.30 GHz Prime + Fast Ramp) ----------------
            write_node "/sys/devices/system/cpu/cpufreq/boost" "1"
            set_lowbatt_throttle_disabled "1"

            write_node "/sys/devices/system/cpu/cpu2/core_ctl/max_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/not_preferred" "0 0 0"

            write_node "/sys/devices/system/cpu/cpu5/core_ctl/max_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/not_preferred" "0 0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "250"

            write_node "/sys/devices/system/cpu/cpu7/core_ctl/max_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/not_preferred" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "250"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0x00"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "$P7_MAX"
            write_node "/proc/sys/walt/sched_fmax_cap" "${P0_MAX} ${P2_MAX} ${P5_MAX} ${P7_MAX}"
            write_node "/proc/sys/walt/sched_pipeline_cpus" "252"
            write_node "/proc/sys/walt/sched_coloc_busy_hyst_cpu_busy_pct" "10 10 10 10 10 10 10 20"
            write_node "/proc/sys/walt/sched_util_busy_hysteresis_enable_cpus" "0"
            write_node "/proc/sys/walt/sched_heavy_nr" "3"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "290"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1344000 0 1401600 0 0 0 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "100"
            set_walt_migrate "78 78 82" "65 65 70" "78" "65"

            apply_policy_bounds 0 883200 "$P0_MAX" 8000 1 1440000 75
            apply_policy_bounds 2 1075200 "$P2_MAX" 8000 1 2131200 75
            apply_policy_bounds 5 960000 "$P5_MAX" 8000 1 1958400 75
            apply_policy_bounds 7 1228800 "$P7_MAX" 8000 1 2400000 75

            if [ -d "$KGSL" ]; then
                PERF_MIN_PWR=8
                [ "$PERF_MIN_PWR" -gt "$LOWEST_PWR" ] && PERF_MIN_PWR="$LOWEST_PWR"
                write_node "${KGSL}/force_rail_on" "0"
                write_node "${KGSL}/force_clk_on" "0"
                write_node "${KGSL}/force_bus_on" "0"
                write_node "${KGSL}/force_no_nap" "0"
                write_node "${KGSL}/max_pwrlevel" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/min_pwrlevel" "$PERF_MIN_PWR"
                write_node "${KGSL}/bus_split" "1"
                write_node "${KGSL}/idle_timer" "100"
            fi

            for dev in "$BUS"/*; do
                [ -r "$dev/hw_min_freq" ] && write_node "$dev/boost_freq" "$(cat "$dev/hw_min_freq" 2>/dev/null)"
            done
            if [ -r "$BUS/LLCC/available_frequencies" ]; then
                LLCC_MID=$(pick_opp_ge_file "$BUS/LLCC/available_frequencies" "600000" "600000")
                write_node "$BUS/LLCC/boost_freq" "$LLCC_MID"
            fi
            if [ -r "$BUS/L3/available_frequencies" ]; then
                L3_MID=$(pick_opp_ge_file "$BUS/L3/available_frequencies" "1190400" "1190400")
                write_node "$BUS/L3/boost_freq" "$L3_MID"
            fi
            for bw in "$BUS"/UBWCP/*bwmon-ubwcp "$BUS"/LLCC/*bwmon-llcc "$BUS"/DDR/*bwmon-ddr; do
                write_node "$bw/window_ms" "20"
            done
            for dp in "$BUS"/DDR/*prime; do
                write_node "$dp/freq_scale_floor_mhz" "1708"
            done

            write_node "$UFS_CLK" "1"
            for dm in /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${dm}/queue/read_ahead_kb" "512"
            done
            write_node "/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled" "N"
            ;;

        3)
            # ---------------- 3: GAMING (UNLEASHED GOAT 120 FPS + 3.30 GHz PRIME) ----------------
            write_node "/sys/devices/system/cpu/cpufreq/boost" "1"
            set_lowbatt_throttle_disabled "1"

            # Unpark & mark ALL A720 + Cortex-X4 Prime cores PREFERRED so GameThread
            # locks directly onto 3.30 GHz CPU7 with zero core-halting!
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/max_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/not_preferred" "0 0 0"

            write_node "/sys/devices/system/cpu/cpu5/core_ctl/max_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/not_preferred" "0 0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "1000"

            write_node "/sys/devices/system/cpu/cpu7/core_ctl/max_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/not_preferred" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "1000"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0x00"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "$P7_MAX"
            write_node "/proc/sys/walt/sched_fmax_cap" "${P0_MAX} ${P2_MAX} ${P5_MAX} ${P7_MAX}"
            # 252 = 0xFC = CPU2..CPU7 all unlocked for WALT 120Hz render pipeline pinning
            write_node "/proc/sys/walt/sched_pipeline_cpus" "252"
            # 0% busy barrier on CPU7 so Prime Cortex-X4 takes main GameThread immediately
            write_node "/proc/sys/walt/sched_coloc_busy_hyst_cpu_busy_pct" "10 10 10 10 10 10 10 0"
            write_node "/proc/sys/walt/sched_util_busy_hysteresis_enable_cpus" "255"
            write_node "/proc/sys/walt/sched_util_busy_hyst_cpu_util" "15 15 15 15 15 15 15 5"
            write_node "/proc/sys/walt/sched_heavy_nr" "4"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "220"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1555200 0 2131200 0 0 2054400 0 2400000"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "120"
            set_walt_migrate "65 65 70" "50 50 55" "65" "50"

            # High locked gaming floors + instant jump to max clock (2.27/3.15/2.96/3.30 GHz)
            # + 25ms (3 frames @ 120Hz) hold so clocks never dip mid-firefight!
            apply_policy_bounds 0 1344000 "$P0_MAX" 25000 1 "$P0_MAX" 60
            apply_policy_bounds 2 1958400 "$P2_MAX" 25000 1 "$P2_MAX" 60
            apply_policy_bounds 5 1843200 "$P5_MAX" 25000 1 "$P5_MAX" 60
            apply_policy_bounds 7 2400000 "$P7_MAX" 25000 1 "$P7_MAX" 55

            if [ -d "$KGSL" ]; then
                # pwrlevel 5 = 629 MHz locked gaming floor -> 0 = 903 MHz Turbo, zero nap/throttling
                GAME_MIN_PWR=5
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
                DDR_GAME=$(pick_opp_ge_file "$BUS/DDR/available_frequencies" "2092000" "2092000")
                write_node "$BUS/DDR/boost_freq" "$DDR_GAME"
            fi
            for bw in "$BUS"/UBWCP/*bwmon-ubwcp "$BUS"/LLCC/*bwmon-llcc "$BUS"/DDR/*bwmon-ddr; do
                write_node "$bw/window_ms" "10"
            done
            for dp in "$BUS"/DDR/*prime; do
                write_node "$dp/freq_scale_floor_mhz" "2736"
            done

            # Lock UFS 4.0 clocks at full speed for zero texture/shader streaming micro-stutter
            write_node "$UFS_CLK" "0"
            for dm in /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${dm}/queue/read_ahead_kb" "1024"
            done
            write_node "/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled" "N"
            ;;

        *)
            # ---------------- 1: BALANCED (DEFAULT DAILY DRIVER) ----------------
            write_node "/sys/devices/system/cpu/cpufreq/boost" "1"
            set_lowbatt_throttle_disabled "0"

            write_node "/sys/devices/system/cpu/cpu2/core_ctl/max_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/not_preferred" "0 0 0"

            write_node "/sys/devices/system/cpu/cpu5/core_ctl/max_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/not_preferred" "1 1"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "100"

            write_node "/sys/devices/system/cpu/cpu7/core_ctl/max_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/not_preferred" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "100"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0x60"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "1190400"
            write_node "/proc/sys/walt/sched_fmax_cap" "1900800 2803200 2803200 ${P7_MAX}"
            write_node "/proc/sys/walt/sched_pipeline_cpus" "28"
            write_node "/proc/sys/walt/sched_coloc_busy_hyst_cpu_busy_pct" "10 10 10 10 10 10 10 95"
            write_node "/proc/sys/walt/sched_util_busy_hysteresis_enable_cpus" "255"
            write_node "/proc/sys/walt/sched_util_busy_hyst_cpu_util" "15 15 15 15 15 15 15 15"
            write_node "/proc/sys/walt/sched_heavy_nr" "3"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "325"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1248000 0 0 0 0 0 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "80"
            set_walt_migrate "95 95 95" "85 85 85" "90" "80"

            apply_policy_bounds 0 556800 "$P0_MAX" 0 1 1248000 85
            apply_policy_bounds 2 614400 "$P2_MAX" 0 1 1728000 85
            apply_policy_bounds 5 499200 "$P5_MAX" 0 1 1651200 85
            apply_policy_bounds 7 672000 "$P7_MAX" 0 1 1958400 85

            if [ -d "$KGSL" ]; then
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
                write_node "$bw/window_ms" "40"
            done
            for dp in "$BUS"/DDR/*prime; do
                write_node "$dp/freq_scale_floor_mhz" "1500"
            done

            write_node "$UFS_CLK" "1"
            for dm in /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${dm}/queue/read_ahead_kb" "512"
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
