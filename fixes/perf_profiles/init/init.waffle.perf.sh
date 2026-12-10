#!/vendor/bin/sh
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Sovereign SM8650 WALT 4-Profile Hardware Controller for OnePlus 12 (waffle)
# Profiles:
#   0 = Power saving  (extended battery, efficiency-biased WALT & GPU cap)
#   1 = Balanced      (stock WALT responsiveness + cool daily battery life)
#   2 = Performance   (uncapped silicon clocks, warm Gold+ cores, fast bus ramp)
#   3 = Gaming        (sustained 120 FPS, zero core-halting, 8.33ms WALT frame
#                      migration, warm Adreno 750 & LLCC/L3 floors, UFS 4.0 lock)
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

read_last_int() {
    if [ -r "$1" ]; then
        last=""
        for tok in $(cat "$1" 2>/dev/null); do
            last="$tok"
        done
        if [ -n "$last" ]; then
            echo "$last"
            return
        fi
    fi
    echo "$2"
}

# Pick highest OPP <= target_khz (or lowest OPP >= target_khz when dir="ge")
pick_opp_ge() {
    avail_file="$1"
    target="$2"
    fallback="$3"
    if [ -r "$avail_file" ]; then
        first=""
        last=""
        for f in $(cat "$avail_file" 2>/dev/null); do
            [ -z "$first" ] && first="$f"
            last="$f"
            if [ "$f" -ge "$target" ] 2>/dev/null; then
                echo "$f"
                return
            fi
        done
        [ -n "$last" ] && { echo "$last"; return; }
    fi
    echo "$fallback"
}

pick_opp_le() {
    avail_file="$1"
    target="$2"
    fallback="$3"
    if [ -r "$avail_file" ]; then
        best=""
        first=""
        for f in $(cat "$avail_file" 2>/dev/null); do
            [ -z "$first" ] && first="$f"
            if [ "$f" -le "$target" ] 2>/dev/null; then
                best="$f"
            fi
        done
        [ -n "$best" ] && { echo "$best"; return; }
        [ -n "$first" ] && { echo "$first"; return; }
    fi
    echo "$fallback"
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
    [ ! -d "$pol" ] && return

    hw_min=$(read_first_int "${pol}/cpuinfo_min_freq" "556800")
    hw_max=$(read_first_int "${pol}/cpuinfo_max_freq" "3302400")
    valid_min=$(pick_opp_ge "${pol}/scaling_available_frequencies" "$target_min" "$hw_min")
    valid_max=$(pick_opp_le "${pol}/scaling_available_frequencies" "$target_max" "$hw_max")
    [ "$valid_min" -gt "$valid_max" ] 2>/dev/null && valid_min="$valid_max"

    # Widen first so scaling_min_freq <= scaling_max_freq always holds
    write_node "${pol}/scaling_max_freq" "$hw_max"
    write_node "${pol}/scaling_min_freq" "$hw_min"
    write_node "${pol}/scaling_min_freq" "$valid_min"
    write_node "${pol}/scaling_max_freq" "$valid_max"

    write_node "${pol}/walt/up_rate_limit_us" "0"
    write_node "${pol}/walt/down_rate_limit_us" "$down_rl"
}

apply_profile() {
    MODE="$1"

    P0_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy0/cpuinfo_max_freq" "2265600")
    P2_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy2/cpuinfo_max_freq" "3148800")
    P5_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy5/cpuinfo_max_freq" "2956800")
    P7_MAX=$(read_first_int "/sys/devices/system/cpu/cpufreq/policy7/cpuinfo_max_freq" "3302400")

    KGSL="/sys/class/kgsl/kgsl-3d0"
    NUM_PWR=$(read_first_int "${KGSL}/num_pwrlevels" "11")
    LOWEST_PWR=$((NUM_PWR - 1))
    [ "$LOWEST_PWR" -lt 0 ] && LOWEST_PWR=0

    BUS="/sys/devices/system/cpu/bus_dcvs"
    UFS_CLK="/sys/devices/platform/soc/1d84000.ufshc/clkscale_enable"

    # Keep core_ctl enabled on cpu5 & cpu7 across all modes for msm_performance notifier
    write_node "/sys/devices/system/cpu/cpu0/core_ctl/enable" "0"
    write_node "/sys/devices/system/cpu/cpu2/core_ctl/enable" "0"
    write_node "/sys/devices/system/cpu/cpu5/core_ctl/enable" "1"
    write_node "/sys/devices/system/cpu/cpu7/core_ctl/enable" "1"

    case "$MODE" in
        0)
            # ---------------- 0: POWER SAVING ----------------
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "50"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "50"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0xE0"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "1190400"
            write_node "/proc/sys/walt/sched_fmax_cap" "1555200 2054400 2054400 2265600"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "350"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "0 0 0 0 0 0 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "0"
            set_walt_migrate "98 98 98" "90 90 90" "95" "85"

            apply_policy_bounds 0 556800 1708800 0
            apply_policy_bounds 2 614400 2265600 0
            apply_policy_bounds 5 499200 2265600 0
            apply_policy_bounds 7 672000 2400000 0

            if [ -d "$KGSL" ]; then
                PS_MAX_PWR=3
                [ "$PS_MAX_PWR" -gt "$LOWEST_PWR" ] && PS_MAX_PWR="$LOWEST_PWR"
                write_node "${KGSL}/max_pwrlevel" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/max_pwrlevel" "$PS_MAX_PWR"
                write_node "${KGSL}/force_no_nap" "0"
                write_node "${KGSL}/bus_split" "1"
                write_node "${KGSL}/idle_timer" "64"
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

            write_node "$UFS_CLK" "1"
            for dm in /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${dm}/queue/read_ahead_kb" "128"
            done
            write_node "/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled" "N"
            ;;

        2)
            # ---------------- 2: PERFORMANCE ----------------
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "250"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "250"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0x00"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "$P7_MAX"
            write_node "/proc/sys/walt/sched_fmax_cap" "${P0_MAX} ${P2_MAX} ${P5_MAX} ${P7_MAX}"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "290"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1440000 0 1382400 0 0 0 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "120"
            set_walt_migrate "85 85 88" "75 75 78" "85" "70"

            apply_policy_bounds 0 883200 "$P0_MAX" 8000
            apply_policy_bounds 2 960000 "$P2_MAX" 8000
            apply_policy_bounds 5 844800 "$P5_MAX" 8000
            apply_policy_bounds 7 902400 "$P7_MAX" 8000

            if [ -d "$KGSL" ]; then
                write_node "${KGSL}/max_pwrlevel" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/force_no_nap" "0"
                write_node "${KGSL}/bus_split" "1"
                write_node "${KGSL}/idle_timer" "100"
            fi

            for dev in "$BUS"/*; do
                [ -r "$dev/hw_min_freq" ] && write_node "$dev/boost_freq" "$(cat "$dev/hw_min_freq" 2>/dev/null)"
            done
            if [ -r "$BUS/LLCC/available_frequencies" ]; then
                LLCC_MID=$(pick_opp_ge "$BUS/LLCC/available_frequencies" "600000" "600000")
                write_node "$BUS/LLCC/boost_freq" "$LLCC_MID"
            fi
            if [ -r "$BUS/L3/available_frequencies" ]; then
                L3_MID=$(pick_opp_ge "$BUS/L3/available_frequencies" "1190400" "1190400")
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
            # ---------------- 3: GAMING (PEAK SUSTAINED 120 FPS) ----------------
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "2"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "500"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "1"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "500"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0x00"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "$P7_MAX"
            write_node "/proc/sys/walt/sched_fmax_cap" "${P0_MAX} ${P2_MAX} ${P5_MAX} ${P7_MAX}"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "250"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1440000 0 1612800 0 0 1612800 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "120"
            set_walt_migrate "80 80 85" "65 65 70" "80" "65"

            apply_policy_bounds 0 1113600 "$P0_MAX" 16000
            apply_policy_bounds 2 1267200 "$P2_MAX" 16000
            apply_policy_bounds 5 1152000 "$P5_MAX" 16000
            apply_policy_bounds 7 1228800 "$P7_MAX" 16000

            if [ -d "$KGSL" ]; then
                GAME_MIN_PWR=$((LOWEST_PWR - 2))
                [ "$GAME_MIN_PWR" -lt 0 ] && GAME_MIN_PWR=0
                write_node "${KGSL}/max_pwrlevel" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/min_pwrlevel" "$GAME_MIN_PWR"
                write_node "${KGSL}/force_no_nap" "1"
                write_node "${KGSL}/bus_split" "1"
                write_node "${KGSL}/idle_timer" "120"
            fi

            if [ -r "$BUS/LLCC/available_frequencies" ]; then
                LLCC_GAME=$(pick_opp_ge "$BUS/LLCC/available_frequencies" "806000" "806000")
                write_node "$BUS/LLCC/boost_freq" "$LLCC_GAME"
            fi
            if [ -r "$BUS/L3/available_frequencies" ]; then
                L3_GAME=$(pick_opp_ge "$BUS/L3/available_frequencies" "1612800" "1612800")
                write_node "$BUS/L3/boost_freq" "$L3_GAME"
            fi
            if [ -r "$BUS/DDR/available_frequencies" ]; then
                DDR_GAME=$(pick_opp_ge "$BUS/DDR/available_frequencies" "1555000" "1555000")
                write_node "$BUS/DDR/boost_freq" "$DDR_GAME"
            fi
            for bw in "$BUS"/UBWCP/*bwmon-ubwcp "$BUS"/LLCC/*bwmon-llcc "$BUS"/DDR/*bwmon-ddr; do
                write_node "$bw/window_ms" "16"
            done
            for dp in "$BUS"/DDR/*prime; do
                write_node "$dp/freq_scale_floor_mhz" "2092"
            done

            # Eliminate UFS 4.0 asset/shader streaming stalls while in active gameplay
            write_node "$UFS_CLK" "0"
            for dm in /sys/block/dm-0 /sys/block/dm-1 /sys/block/dm-2; do
                write_node "${dm}/queue/read_ahead_kb" "1024"
            done
            write_node "/sys/devices/system/cpu/qcom_lpm/parameters/sleep_disabled" "N"
            ;;

        *)
            # ---------------- 1: BALANCED (DEFAULT) ----------------
            write_node "/sys/devices/system/cpu/cpu2/core_ctl/min_cpus" "3"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu5/core_ctl/offline_delay_ms" "100"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/min_cpus" "0"
            write_node "/sys/devices/system/cpu/cpu7/core_ctl/offline_delay_ms" "100"

            write_node "/proc/sys/walt/sched_sbt_pause_cpus" "0x60"
            write_node "/proc/sys/walt/sched_max_freq_partial_halt" "1190400"
            write_node "/proc/sys/walt/sched_fmax_cap" "1804800 2707200 2707200 3187200"
            write_node "/proc/sys/walt/walt_low_latency_task_threshold" "325"
            write_node "/proc/sys/walt/input_boost/input_boost_freq" "1248000 0 0 0 0 0 0 0"
            write_node "/proc/sys/walt/input_boost/input_boost_ms" "100"
            set_walt_migrate "95 95 95" "85 85 85" "90" "80"

            apply_policy_bounds 0 556800 "$P0_MAX" 0
            apply_policy_bounds 2 614400 "$P2_MAX" 0
            apply_policy_bounds 5 499200 "$P5_MAX" 0
            apply_policy_bounds 7 672000 "$P7_MAX" 0

            if [ -d "$KGSL" ]; then
                write_node "${KGSL}/max_pwrlevel" "0"
                write_node "${KGSL}/min_pwrlevel" "$LOWEST_PWR"
                write_node "${KGSL}/force_no_nap" "0"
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
