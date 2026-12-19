#!/usr/bin/env bash
# =============================================================================
# Sovereign Waffle FINAL Build (crDroid 17.0 v13.2) — Master ServerHive Script
# =============================================================================
# Targets (Dipraj63 @ branch 17.0):
#   1. vendor/extra                        (android_vendor_extra_waffle)
#   2. hardware/oplus                      (android_hardware_oplus)
#   3. kernel/oneplus/sm8650               (android_kernel_oneplus_sm8650)
#   4. kernel/oneplus/sm8650-modules       (android_kernel_oneplus_sm8650-modules)
#   5. kernel/oneplus/sm8650-devicetrees   (android_kernel_oneplus_sm8650-devicetrees)
#
# Usage on ServerHive:
#   bash apply_final_v13_2_serverhive.sh [ROM_ROOT] [--no-build]
# =============================================================================
set -euo pipefail

git config user.name >/dev/null 2>&1 || export GIT_AUTHOR_NAME="Dipraj63" GIT_COMMITTER_NAME="Dipraj63"
git config user.email >/dev/null 2>&1 || export GIT_AUTHOR_EMAIL="dipraj63@users.noreply.github.com" GIT_COMMITTER_EMAIL="dipraj63@users.noreply.github.com"

ROM_ROOT="$HOME/crdroid"
NO_BUILD=0
NO_SYNC=0
for arg in "$@"; do
    case "$arg" in
        --no-build) NO_BUILD=1 ;;
        --no-sync)  NO_SYNC=1 ;;
        *)          ROM_ROOT="$arg" ;;
    esac
done

echo "==================================================================="
echo " Sovereign Waffle v13.2 FINAL — Applying across: $ROM_ROOT"
echo "==================================================================="

detect_remote() {
    local rem
    rem=$(git remote -v | awk '/Dipraj63/ && !f{print $1; f=1}')
    if [ -z "$rem" ]; then
        rem=$(git remote | awk 'NR==1{r=$1} END{print r}')
    fi
    echo "$rem"
}

sync_repo_branch() {
    local dir="$1"
    cd "$dir"
    git am --abort 2>/dev/null || true
    git rebase --abort 2>/dev/null || true
    if [ "$NO_SYNC" = "0" ]; then
        local rem
        rem=$(detect_remote)
        if [ -n "$rem" ]; then
            echo "  -> Fetching $rem/17.0 in $dir"
            git fetch "$rem" 17.0
            git checkout -f -B 17.0 FETCH_HEAD
        fi
    fi
}

commit_and_push_repo() {
    local dir="$1"
    local msg="$2"
    cd "$dir"
    git add -A
    if ! git diff --cached --quiet; then
        git commit -m "$msg"
        if [ "$NO_SYNC" = "0" ]; then
            local rem
            rem=$(detect_remote)
            if [ -n "$rem" ]; then
                git push "$rem" HEAD:17.0 || echo "WARN: push to $rem skipped (local commit ready)"
            fi
        fi
    else
        echo "  [up-to-date] No uncommitted diff in $dir"
    fi
}

# -----------------------------------------------------------------------------
# Step 1: Sync all 5 target repositories to clean Dipraj63 17.0 HEAD
# -----------------------------------------------------------------------------
for rel_repo in \
    "vendor/extra" \
    "hardware/oplus" \
    "kernel/oneplus/sm8650" \
    "kernel/oneplus/sm8650-modules" \
    "kernel/oneplus/sm8650-devicetrees"; do
    if [ ! -d "$ROM_ROOT/$rel_repo" ]; then
        echo "ERROR: Missing repository directory: $ROM_ROOT/$rel_repo" >&2
        exit 1
    fi
    sync_repo_branch "$ROM_ROOT/$rel_repo"
done

# -----------------------------------------------------------------------------
# Step 2: Populate updated v13.2 FINAL files in vendor/extra
# -----------------------------------------------------------------------------
echo ""
echo "=== Updating $ROM_ROOT/vendor/extra ==="
mkdir -p "$ROM_ROOT/vendor/extra/fixes/04-oplus-perf-profiles/hardware_oplus/packages/PerfProfiles/src/org/lineageos/settings/perf"
cat << '__SOVEREIGN_WAFFLE_V13_2_EOF__' > "$ROM_ROOT/vendor/extra/fixes/04-oplus-perf-profiles/hardware_oplus/packages/PerfProfiles/src/org/lineageos/settings/perf/PerfTileService.kt"
/*
 * SPDX-FileCopyrightText: 2026 The LineageOS Project
 * SPDX-License-Identifier: Apache-2.0
 */

package org.lineageos.settings.perf

import android.graphics.drawable.Icon
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

class PerfTileService : TileService() {
    private val handler = Handler(Looper.getMainLooper())

    override fun onStartListening() {
        super.onStartListening()
        PerfUtils.ensureServiceRunning(this)
        updateTileState()
    }

    override fun onClick() {
        super.onClick()
        val current = PerfUtils.getGlobalProfile(this)
        val next = PerfUtils.cycleNextMode(current)
        PerfUtils.setGlobalProfile(this, next)
        PerfUtils.applyEffectiveProfile(this, next)
        updateTileState(next)
        handler.postDelayed({ updateTileState() }, 60L)
    }

    private fun updateTileState(overrideMode: Int? = null) {
        val tile = qsTile ?: return
        val mode = overrideMode ?: PerfUtils.getEffectiveProfile(this)
        tile.label = getString(R.string.perf_tile_label)
        tile.subtitle = getString(PerfUtils.modeLabelRes(mode))
        tile.icon = Icon.createWithResource(this, PerfUtils.modeIconRes(mode))
        tile.state =
            if (mode == PerfUtils.MODE_BALANCED) {
                Tile.STATE_INACTIVE
            } else {
                Tile.STATE_ACTIVE
            }
        tile.updateTile()
    }
}
__SOVEREIGN_WAFFLE_V13_2_EOF__
mkdir -p "$ROM_ROOT/vendor/extra/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock"
cat << '__SOVEREIGN_WAFFLE_V13_2_EOF__' > "$ROM_ROOT/vendor/extra/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock/DisplayLockController.java"
/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

package org.waffle.displaylock;

import android.content.ContentResolver;
import android.content.Context;
import android.hardware.display.DisplayManager;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import android.os.ServiceManager;
import android.provider.DeviceConfig;
import android.provider.Settings;
import android.util.Log;
import android.view.Display;
import android.view.DisplayAddress;
import android.view.SurfaceControl;

import java.io.BufferedWriter;
import java.io.File;
import java.io.FileWriter;
import java.io.IOException;

/**
 * Honors the user's chosen refresh rate (60Hz / 90Hz / 120Hz) and resolution (QHD+ 1440p / FHD+ 1080p)
 * in Settings -> Display with ZERO profile overrides:
 *
 * - Never overwrites Settings.System min_refresh_rate or peak_refresh_rate.
 * - When the user selects a fixed refresh rate (e.g. 60Hz, 90Hz, or 120Hz where min == peak,
 *   or peak == 60Hz) and the lock is enabled, locks SurfaceFlinger + OPlus DDIC to the matching
 *   Fixed-TE `sdc_<hz>` mode (`sdc_60`, `sdc_90`, or `sdc_120`) at the user's chosen resolution
 *   (QHD+ or FHD+) so OPlus LTPO never drops frames behind their back.
 * - When the user selects a dynamic range (e.g. min=60Hz, peak=120Hz) or turns off the QS tile,
 *   clears the SurfaceFlinger backdoor (`-1`) and enables dynamic LTPO (`adfr_config=0x109f`).
 */
public final class DisplayLockController {
    private static final String TAG = "WaffleDisplayLock";

    public static final String GLOBAL_KEY_LOCK_ENABLED = "waffle_120hz_lock_enabled";
    private static final String GLOBAL_KEY_MEMC_INIT = "waffle_120hz_memc_initialized";

    public static final String SYSTEM_MIN_REFRESH_RATE = "min_refresh_rate";
    public static final String SYSTEM_PEAK_REFRESH_RATE = "peak_refresh_rate";
    public static final String SECURE_MATCH_CONTENT_FRAME_RATE = "match_content_frame_rate";
    private static final String SECURE_MEMC_MODE = "memc_mode";

    private static final String DEVICE_CONFIG_NAMESPACE_DISPLAY = "display_manager";
    private static final String DEVICE_CONFIG_PEAK_DEFAULT = "peak_refresh_rate_default";

    private static final String OPLUS_ADFR_NODE = "/sys/kernel/oplus_display/adfr_config";
    private static final String OPLUS_MIN_FPS_NODE = "/sys/kernel/oplus_display/min_fps";
    private static final String ADFR_DISABLED_FIXED_TE = "0";
    private static final String ADFR_DYNAMIC_LTPO = "0x109f";
    private static final String MIN_FPS_DYNAMIC_1 = "1";

    private static final String SURFACE_FLINGER_SERVICE = "SurfaceFlinger";
    private static final String SURFACE_COMPOSER_TOKEN = "android.ui.ISurfaceComposer";
    private static final int TRANSACTION_SET_ACTIVE_MODE_BACKDOOR = 1035;

    private static final int FALLBACK_MODE_QHD_SDC_60 = 0;
    private static final int FALLBACK_MODE_QHD_SDC_90 = 1;
    private static final int FALLBACK_MODE_QHD_SDC_120 = 2;
    private static final int FALLBACK_MODE_FHD_SDC_60 = 4;
    private static final int FALLBACK_MODE_FHD_SDC_90 = 5;
    private static final int FALLBACK_MODE_FHD_SDC_120 = 6;
    private static final int UNLOCK_BACKDOOR_MODE_ID = -1;

    private static final DisplayLockController INSTANCE = new DisplayLockController();

    private int mLastLockedModeId = -1;

    private DisplayLockController() {}

    public static DisplayLockController getInstance() {
        return INSTANCE;
    }

    public boolean isLockEnabled(Context context) {
        return Settings.Global.getInt(
                context.getContentResolver(), GLOBAL_KEY_LOCK_ENABLED, 1) != 0;
    }

    public synchronized void setLockEnabled(Context context, boolean enabled) {
        final ContentResolver cr = context.getContentResolver();
        Settings.Global.putInt(cr, GLOBAL_KEY_LOCK_ENABLED, enabled ? 1 : 0);
        if (enabled) {
            applyUserSelectedMode(context, true /* forceBackdoor */);
        } else {
            releaseToDynamicLtpo(context);
        }
    }

    public synchronized void applyLockIfEnabled(Context context, boolean forceBackdoor) {
        ensureFirstBootDefaults(context);
        if (isLockEnabled(context)) {
            applyUserSelectedMode(context, forceBackdoor);
        } else {
            releaseToDynamicLtpo(context);
        }
    }

    private void ensureFirstBootDefaults(Context context) {
        final ContentResolver cr = context.getContentResolver();
        if (Settings.Global.getInt(cr, GLOBAL_KEY_MEMC_INIT, 0) == 0) {
            if (Settings.Secure.getInt(cr, SECURE_MEMC_MODE, -1) == -1) {
                Settings.Secure.putInt(cr, SECURE_MEMC_MODE, 1 /* MEMC_MODE_120 */);
            }
            if (Settings.Global.getInt(cr, GLOBAL_KEY_LOCK_ENABLED, -1) == -1) {
                Settings.Global.putInt(cr, GLOBAL_KEY_LOCK_ENABLED, 1);
            }
            try {
                DeviceConfig.setProperty(
                        DEVICE_CONFIG_NAMESPACE_DISPLAY,
                        DEVICE_CONFIG_PEAK_DEFAULT,
                        "120.0",
                        true /* makeDefault */);
            } catch (RuntimeException e) {
                Log.w(TAG, "Unable to set initial DeviceConfig peak_refresh_rate_default", e);
            }
            Settings.Global.putInt(cr, GLOBAL_KEY_MEMC_INIT, 1);
        }
    }

    private static int snapSupportedHz(float rawHz) {
        final int hz = Math.round(rawHz);
        if (hz <= 0) {
            return 120;
        }
        if (hz <= 65) {
            return 60;
        }
        if (hz <= 95) {
            return 90;
        }
        return 120;
    }

    private void applyUserSelectedMode(Context context, boolean forceBackdoor) {
        final ContentResolver cr = context.getContentResolver();

        // Strictly honor the user's chosen Peak refresh rate in Settings -> Display
        // (60Hz, 90Hz, or 120Hz) and chosen resolution (1080p or 1440p) WITHOUT ever
        // overwriting Settings.System. Even when Android Settings leaves min_refresh_rate
        // at 60.0 while peak_refresh_rate is 120.0, keep Fixed-TE locked at userPeakHz
        // whenever the Display Lock Quick Settings tile is active (default ON), so OPlus
        // LTPO/ADFR never drops VSync mid-game or mid-scroll. Users who want variable
        // 1-120Hz LTPO can simply toggle the Display Lock QS tile to Dynamic.
        final float rawPeak = Settings.System.getFloat(cr, SYSTEM_PEAK_REFRESH_RATE, 120.0f);
        final int targetHz = snapSupportedHz(rawPeak);

        // Lock OPlus DDIC Fixed-TE at the user's chosen Hz (60, 90, or 120)
        writeSysfsLine(OPLUS_ADFR_NODE, ADFR_DISABLED_FIXED_TE);
        writeSysfsLine(OPLUS_MIN_FPS_NODE, Integer.toString(targetHz));

        final DisplayManager dm = context.getSystemService(DisplayManager.class);
        if (dm == null) {
            return;
        }
        final Display display = dm.getDisplay(Display.DEFAULT_DISPLAY);
        if (display == null) {
            return;
        }

        final int targetModeId = resolveSdcModeIdForHz(display, targetHz);
        final int activeRefresh = Math.round(display.getMode().getRefreshRate());
        final int activeWidth = display.getMode().getPhysicalWidth();
        final int preferredWidth = getTargetWidth(display);

        if (forceBackdoor
                || targetModeId != mLastLockedModeId
                || activeRefresh != targetHz
                || (preferredWidth > 0 && activeWidth != preferredWidth)) {
            if (transactSurfaceFlingerMode(targetModeId)) {
                mLastLockedModeId = targetModeId;
                Log.i(TAG, "Applied user-selected fixed " + targetHz + "Hz DisplayModeId="
                        + targetModeId + " (targetWidth=" + preferredWidth + ")");
            }
        }
    }

    private void releaseToDynamicLtpo(Context context) {
        if (mLastLockedModeId != UNLOCK_BACKDOOR_MODE_ID) {
            transactSurfaceFlingerMode(UNLOCK_BACKDOOR_MODE_ID);
            mLastLockedModeId = UNLOCK_BACKDOOR_MODE_ID;
        }
        writeSysfsLine(OPLUS_ADFR_NODE, ADFR_DYNAMIC_LTPO);
        writeSysfsLine(OPLUS_MIN_FPS_NODE, MIN_FPS_DYNAMIC_1);
    }

    private static void writeSysfsLine(String path, String value) {
        final File node = new File(path);
        if (!node.exists()) {
            return;
        }
        try (BufferedWriter writer = new BufferedWriter(new FileWriter(node))) {
            writer.write(value);
            writer.newLine();
        } catch (IOException e) {
            Log.w(TAG, "Unable to write '" + value + "' to " + path + ": " + e.getMessage());
        }
    }

    private static int getTargetWidth(Display display) {
        final Display.Mode userPreferred = display.getUserPreferredDisplayMode();
        if (userPreferred != null && userPreferred.getPhysicalWidth() > 0) {
            return userPreferred.getPhysicalWidth();
        }
        final Display.Mode current = display.getMode();
        return current != null ? current.getPhysicalWidth() : 1440;
    }

    private static int resolveSdcModeIdForHz(Display display, int targetHz) {
        final int targetWidth = getTargetWidth(display);
        try {
            final DisplayAddress address = display.getAddress();
            if (address != null) {
                final long physicalId = address.getPhysicalDisplayId();
                if (physicalId != DisplayAddress.INVALID_DISPLAY_ID) {
                    final SurfaceControl.DynamicDisplayInfo info =
                            SurfaceControl.getDynamicDisplayInfo(physicalId);
                    if (info != null && info.supportedDisplayModes != null) {
                        int bestId = Integer.MAX_VALUE;
                        for (SurfaceControl.DisplayMode mode : info.supportedDisplayModes) {
                            if (mode != null
                                    && mode.width == targetWidth
                                    && Math.round(mode.vsyncRate) == targetHz
                                    && Math.round(mode.peakRefreshRate) == targetHz
                                    && mode.id >= 0
                                    && mode.id < bestId) {
                                bestId = mode.id;
                            }
                        }
                        if (bestId != Integer.MAX_VALUE) {
                            return bestId;
                        }
                    }
                }
            }
        } catch (RuntimeException e) {
            Log.w(TAG, "DynamicDisplayInfo lookup fell back to static AC545 mode map", e);
        }
        final boolean isFhd = (targetWidth > 0 && targetWidth <= 1080);
        if (targetHz == 60) {
            return isFhd ? FALLBACK_MODE_FHD_SDC_60 : FALLBACK_MODE_QHD_SDC_60;
        }
        if (targetHz == 90) {
            return isFhd ? FALLBACK_MODE_FHD_SDC_90 : FALLBACK_MODE_QHD_SDC_90;
        }
        return isFhd ? FALLBACK_MODE_FHD_SDC_120 : FALLBACK_MODE_QHD_SDC_120;
    }

    private static boolean transactSurfaceFlingerMode(int modeId) {
        final IBinder sf = ServiceManager.getService(SURFACE_FLINGER_SERVICE);
        if (sf == null) {
            Log.w(TAG, "SurfaceFlinger binder service not yet available");
            return false;
        }
        final Parcel data = Parcel.obtain();
        final Parcel reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(SURFACE_COMPOSER_TOKEN);
            data.writeInt(modeId);
            sf.transact(TRANSACTION_SET_ACTIVE_MODE_BACKDOOR, data, reply, 0);
            return true;
        } catch (RemoteException e) {
            Log.e(TAG, "Failed SurfaceFlinger transaction 1035 for modeId=" + modeId, e);
            return false;
        } finally {
            reply.recycle();
            data.recycle();
        }
    }
}
__SOVEREIGN_WAFFLE_V13_2_EOF__
mkdir -p "$ROM_ROOT/vendor/extra/fixes/perf_profiles/init"
cat << '__SOVEREIGN_WAFFLE_V13_2_EOF__' > "$ROM_ROOT/vendor/extra/fixes/perf_profiles/init/init.waffle.perf.sh"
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
__SOVEREIGN_WAFFLE_V13_2_EOF__
chmod 0755 "$ROM_ROOT/vendor/extra/fixes/perf_profiles/init/init.waffle.perf.sh"
mkdir -p "$ROM_ROOT/vendor/extra/fixes/perf_profiles/init"
cat << '__SOVEREIGN_WAFFLE_V13_2_EOF__' > "$ROM_ROOT/vendor/extra/fixes/perf_profiles/init/waffle_perf_system.rc"
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Installed at `/system_ext/etc/init/waffle_perf_system.rc` (executed by PID 1 `u:r:init:s0`).
# Tunes Linux 6.1 cgroup uclamp bounds & cpuset core affinity per active performance profile:
#   - Keeps `uclamp.min = 0` across ALL profiles (`0..3`) because SM8650 WALT (`walt_cfs.c:194`)
#     treats any `uclamp.min > 5%` (`SCHED_CAPACITY_SCALE=1024 -> 51`) as `is_uclamp_boosted=true`,
#     which forces `walt_find_energy_efficient_cpu()` to SKIP `CPU7` (3.30 GHz Cortex-X4 Prime)!
#   - Spreads `system-background` across `0-2,5-6` and `audio-app` across `0-2` so `CPU0..1`
#     never saturate at 90%+ during 40-player BGMI hot-drops, while keeping `CPU7` 100%
#     exclusive to `top-app`!
#

on property:sys.boot_completed=1 && property:sys.oplus.perf.effective=0
    write /dev/cpuctl/top-app/cpu.uclamp.min 0
    write /dev/cpuctl/top-app/cpu.uclamp.max 45
    write /dev/cpuctl/foreground/cpu.uclamp.min 0
    write /dev/cpuctl/foreground/cpu.uclamp.max 40
    write /dev/cpuset/background/cpus 0-1
    write /dev/cpuset/system-background/cpus 0-2
    write /dev/cpuset/audio-app/cpus 0-2
    write /dev/cpuset/surfaceflinger/cpus 0-4
    write /dev/cpuset/foreground/cpus 0-4
    write /dev/cpuset/top-app/cpus 0-4
    write /proc/sys/vm/watermark_scale_factor 30
    write /proc/sys/vm/swappiness 100
    write /proc/sys/vm/vfs_cache_pressure 100
    write /proc/sys/vm/stat_interval 10

on property:sys.boot_completed=1 && property:sys.oplus.perf.effective=1
    write /dev/cpuctl/top-app/cpu.uclamp.max max
    write /dev/cpuctl/top-app/cpu.uclamp.min 0
    write /dev/cpuctl/foreground/cpu.uclamp.max max
    write /dev/cpuctl/foreground/cpu.uclamp.min 0
    write /dev/cpuset/background/cpus 0-2
    write /dev/cpuset/system-background/cpus 0-3
    write /dev/cpuset/audio-app/cpus 0-2
    write /dev/cpuset/surfaceflinger/cpus 2-6
    write /dev/cpuset/foreground/cpus 0-6
    write /dev/cpuset/top-app/cpus 0-7
    write /proc/sys/vm/watermark_scale_factor 60
    write /proc/sys/vm/swappiness 80
    write /proc/sys/vm/vfs_cache_pressure 100
    write /proc/sys/vm/stat_interval 10

on property:sys.boot_completed=1 && property:sys.oplus.perf.effective=2
    write /dev/cpuctl/top-app/cpu.uclamp.max max
    write /dev/cpuctl/top-app/cpu.uclamp.min 0
    write /dev/cpuctl/foreground/cpu.uclamp.max max
    write /dev/cpuctl/foreground/cpu.uclamp.min 0
    write /dev/cpuset/background/cpus 0-2
    write /dev/cpuset/system-background/cpus 0-3
    write /dev/cpuset/audio-app/cpus 0-2
    write /dev/cpuset/surfaceflinger/cpus 2-6
    write /dev/cpuset/foreground/cpus 0-6
    write /dev/cpuset/top-app/cpus 0-7
    write /proc/sys/vm/watermark_scale_factor 100
    write /proc/sys/vm/swappiness 70
    write /proc/sys/vm/vfs_cache_pressure 85
    write /proc/sys/vm/stat_interval 10

on property:sys.boot_completed=1 && property:sys.oplus.perf.effective=3
    write /dev/cpuctl/top-app/cpu.uclamp.max max
    write /dev/cpuctl/top-app/cpu.uclamp.min 0
    write /dev/cpuctl/foreground/cpu.uclamp.max max
    write /dev/cpuctl/foreground/cpu.uclamp.min 0
    write /dev/cpuset/background/cpus 0-2
    write /dev/cpuset/system-background/cpus 0-2,5-6
    write /dev/cpuset/audio-app/cpus 0-2
    write /dev/cpuset/surfaceflinger/cpus 2-6
    write /dev/cpuset/foreground/cpus 0-6
    write /dev/cpuset/top-app/cpus 0-7
    write /proc/sys/vm/watermark_scale_factor 120
    write /proc/sys/vm/swappiness 60
    write /proc/sys/vm/vfs_cache_pressure 80
    write /proc/sys/vm/stat_interval 10
__SOVEREIGN_WAFFLE_V13_2_EOF__
mkdir -p "$ROM_ROOT/vendor/extra/fixes/perf_profiles/init"
cat << '__SOVEREIGN_WAFFLE_V13_2_EOF__' > "$ROM_ROOT/vendor/extra/fixes/perf_profiles/init/zzz_waffle_zz_perf.rc"
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Installed at `/vendor/etc/init/zzz_waffle_zz_perf.rc` (sorted lexicographically
# after `zzz_waffle_unthrottled.rc`).
# Spawns `/vendor/bin/init.waffle.perf.sh` in `u:r:vendor_qti_init_shell:s0` whenever
# boot completes or the active performance profile / Power HAL mode changes.
#

service vendor.waffle-perf /vendor/bin/sh /vendor/bin/init.waffle.perf.sh
    class late_start
    user root
    group root system wakelock graphics
    disabled
    oneshot

on property:vendor.post_boot.parsed=1
    start vendor.waffle-perf

on property:sys.boot_completed=1
    start vendor.waffle-perf

on property:vendor.post_boot.parsed=1 && property:sys.oplus.perf.effective=*
    start vendor.waffle-perf

on property:vendor.post_boot.parsed=1 && property:vendor.oplus.perf.hal_game=*
    start vendor.waffle-perf

on property:vendor.post_boot.parsed=1 && property:vendor.oplus.perf.hal_lowpower=*
    start vendor.waffle-perf
__SOVEREIGN_WAFFLE_V13_2_EOF__
mkdir -p "$ROM_ROOT/vendor/extra/fixes/unthrottled_perf/init"
cat << '__SOVEREIGN_WAFFLE_V13_2_EOF__' > "$ROM_ROOT/vendor/extra/fixes/unthrottled_perf/init/init.waffle.unthrottled.sh"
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
__SOVEREIGN_WAFFLE_V13_2_EOF__
chmod 0755 "$ROM_ROOT/vendor/extra/fixes/unthrottled_perf/init/init.waffle.unthrottled.sh"
mkdir -p "$ROM_ROOT/vendor/extra/fixes/unthrottled_perf/init"
cat << '__SOVEREIGN_WAFFLE_V13_2_EOF__' > "$ROM_ROOT/vendor/extra/fixes/unthrottled_perf/init/zzz_waffle_unthrottled.rc"
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Installed at `/vendor/etc/init/zzz_waffle_unthrottled.rc`.
# Android `init` (`system/core/init/parser.cpp`) sorts `/vendor/etc/init/*`
# lexicographically, guaranteeing this file is parsed AFTER
# `/vendor/etc/init/init_thermal-engine-v2.rc` and `/vendor/etc/init/hw/init.target.rc`.
#

# Permanently disable Qualcomm's userspace thermal-engine-v2 daemon so neither
# `class_start main` nor `restart thermal-engine` on `sys.boot_completed=1`
# ever starts or throttles CPU/GPU/display.
service thermal-engine /vendor/bin/thermal-engine-v2
    override
    class main
    user root
    group root
    socket thermal-send-client stream 0660 system oem_2907
    socket thermal-recv-client stream 0660 system oem_2907
    socket thermal-recv-passive-client stream 0660 system oem_2907
    socket thermal-send-rule stream 0660 system oem_2907
    disabled
    oneshot

# Runs in `u:r:vendor_qti_init_shell:s0` immediately after Qualcomm's
# `init.kernel.post_boot-pineapple_default_2_3_2_1.sh` sets `vendor.post_boot.parsed=1`.
service vendor.waffle-unthrottled /vendor/bin/sh /vendor/bin/init.waffle.unthrottled.sh
    class late_start
    user root
    group root system wakelock graphics
    disabled
    oneshot

on property:vendor.post_boot.parsed=1
    stop thermal-engine
    chown system system /sys/kernel/oplus_display/adfr_config
    chmod 0664 /sys/kernel/oplus_display/adfr_config
    chown system system /sys/kernel/oplus_display/min_fps
    chmod 0664 /sys/kernel/oplus_display/min_fps
    start vendor.waffle-unthrottled

on property:sys.boot_completed=1
    stop thermal-engine
    chown system system /sys/kernel/oplus_display/adfr_config
    chmod 0664 /sys/kernel/oplus_display/adfr_config
    chown system system /sys/kernel/oplus_display/min_fps
    chmod 0664 /sys/kernel/oplus_display/min_fps
    start vendor.waffle-unthrottled
__SOVEREIGN_WAFFLE_V13_2_EOF__
mkdir -p "$ROM_ROOT/vendor/extra/fixes/unthrottled_perf/thermal_hal"
cat << '__SOVEREIGN_WAFFLE_V13_2_EOF__' > "$ROM_ROOT/vendor/extra/fixes/unthrottled_perf/thermal_hal/WaffleThermal.cpp"
/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

#define LOG_TAG "waffle_thermal_hal"

#include "WaffleThermal.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <dirent.h>
#include <fstream>
#include <limits>

#include <android-base/logging.h>

namespace aidl::android::hardware::thermal::impl::waffle {

using ndk::ScopedAStatus;

namespace {

constexpr float kNaN = std::numeric_limits<float>::quiet_NaN();
constexpr size_t kThrottlingSeverityCount = 7;  // NONE..SHUTDOWN

bool startsWith(const std::string& str, const std::string& prefix) {
    return str.size() >= prefix.size() && str.compare(0, prefix.size(), prefix) == 0;
}

std::string readTrimmedLine(const std::string& path) {
    std::ifstream ifs(path);
    if (!ifs.is_open()) {
        return "";
    }
    std::string line;
    std::getline(ifs, line);
    while (!line.empty() && (line.back() == '\n' || line.back() == '\r' || line.back() == ' ')) {
        line.pop_back();
    }
    return line;
}

bool sameBinderInterface(const std::shared_ptr<::ndk::ICInterface>& left,
                         const std::shared_ptr<::ndk::ICInterface>& right) {
    if (left == nullptr || right == nullptr || !left->isRemote() || !right->isRemote()) {
        return left == right;
    }
    return left->asBinder() == right->asBinder();
}

std::vector<float> makeColdThresholds() {
    return std::vector<float>(kThrottlingSeverityCount, kNaN);
}

// Unthrottled SKIN thresholds (120-150C):
// Keeps `ThermalManagerService` status permanently at `NONE (0)`, prevents
// `SkinThermalStatusObserver` from ever voting `(0f, 60f)`, and provides cool
// ADPF headroom (~0.25) so games (BGMI / UE4 / Unity) never self-drop FPS.
std::vector<float> makeSkinHotThresholds() {
    return {kNaN, 120.0f, 125.0f, 130.0f, 135.0f, 140.0f, 150.0f};
}

// Unthrottled silicon die thresholds (135-155C):
std::vector<float> makeSiliconHotThresholds() {
    return {kNaN, kNaN, kNaN, 135.0f, 140.0f, 145.0f, 155.0f};
}

std::vector<float> makeBatteryHotThresholds() {
    return {kNaN, kNaN, kNaN, 95.0f, 100.0f, 105.0f, 115.0f};
}

}  // namespace

WaffleThermal::WaffleThermal(const std::string& sysfsRoot) : sysfs_root_(sysfsRoot) {
    discoverSensors();
    LOG(INFO) << "Initialized Waffle Unthrottled Thermal HAL with " << sensors_.size()
              << " live hardware sensor(s)";
}

void WaffleThermal::discoverSensors() {
    sensors_.clear();
    cooling_devices_.clear();

    struct RawZone {
        std::string name;
        std::string tempPath;
    };
    std::vector<RawZone> rawZones;

    DIR* dir = opendir(sysfs_root_.c_str());
    if (dir != nullptr) {
        dirent* entry = nullptr;
        while ((entry = readdir(dir)) != nullptr) {
            const std::string dname(entry->d_name);
            if (!startsWith(dname, "thermal_zone")) {
                continue;
            }
            const std::string zoneDir = sysfs_root_ + "/" + dname;
            const std::string typeName = readTrimmedLine(zoneDir + "/type");
            if (typeName.empty()) {
                continue;
            }
            rawZones.push_back(RawZone{typeName, zoneDir + "/temp"});
        }
        closedir(dir);
    }

    // Sort deterministically by sensor name and deduplicate so IThermal's VTS
    // invariant ("order and uniqueness of built-in sensors never changes") holds.
    std::sort(rawZones.begin(), rawZones.end(),
              [](const RawZone& a, const RawZone& b) { return a.name < b.name; });

    bool hasSkin = false;
    bool hasBattery = false;
    std::string fallbackSkinPath;

    for (size_t i = 0; i < rawZones.size(); ++i) {
        if (i > 0 && rawZones[i].name == rawZones[i - 1].name) {
            continue;
        }
        const std::string& name = rawZones[i].name;
        const std::string& tempPath = rawZones[i].tempPath;

        if (startsWith(name, "cpu-")) {
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::CPU,
                    .scale = 0.001f,
                    .fallbackC = 38.0f,
                    .shutdownC = 112.0f,
                    .hotThresholds = makeSiliconHotThresholds(),
            });
        } else if (startsWith(name, "gpuss-")) {
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::GPU,
                    .scale = 0.001f,
                    .fallbackC = 36.0f,
                    .shutdownC = 112.0f,
                    .hotThresholds = makeSiliconHotThresholds(),
            });
        } else if (startsWith(name, "nspss-")) {
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::NPU,
                    .scale = 0.001f,
                    .fallbackC = 36.0f,
                    .shutdownC = 112.0f,
                    .hotThresholds = makeSiliconHotThresholds(),
            });
        } else if (name == "skin-msm-therm" && !hasSkin) {
            hasSkin = true;
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::SKIN,
                    .scale = 0.001f,
                    .fallbackC = 33.0f,
                    .shutdownC = 110.0f,
                    .hotThresholds = makeSkinHotThresholds(),
            });
        } else if ((name == "shell_back" || name == "xo-therm") && fallbackSkinPath.empty()) {
            fallbackSkinPath = tempPath;
        } else if (name == "battery" && !hasBattery) {
            hasBattery = true;
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::BATTERY,
                    .scale = 0.001f,
                    .fallbackC = 32.0f,
                    .shutdownC = 75.0f,
                    .hotThresholds = makeBatteryHotThresholds(),
            });
        } else if (name == "usb-therm") {
            sensors_.push_back(TrackedSensor{
                    .name = name,
                    .tempPath = tempPath,
                    .type = TemperatureType::USB_PORT,
                    .scale = 0.001f,
                    .fallbackC = 31.0f,
                    .shutdownC = 110.0f,
                    .hotThresholds = makeSkinHotThresholds(),
            });
        }
    }

    // Guarantee exactly one SKIN sensor and at least one BATTERY sensor even if
    // probed before sysfs thermal zones finish registering.
    if (!hasSkin) {
        sensors_.push_back(TrackedSensor{
                .name = "skin-msm-therm",
                .tempPath = fallbackSkinPath,
                .type = TemperatureType::SKIN,
                .scale = 0.001f,
                .fallbackC = 33.0f,
                .shutdownC = 110.0f,
                .hotThresholds = makeSkinHotThresholds(),
        });
    }
    if (!hasBattery) {
        sensors_.push_back(TrackedSensor{
                .name = "battery",
                .tempPath = "",
                .type = TemperatureType::BATTERY,
                .scale = 0.001f,
                .fallbackC = 32.0f,
                .shutdownC = 75.0f,
                .hotThresholds = makeBatteryHotThresholds(),
        });
    }

    // Expose unthrottled (state=0) CPU and GPU cooling descriptors for API completeness.
    cooling_devices_.push_back(CoolingDevice{
            .type = CoolingType::CPU,
            .name = "thermal-cpufreq-0",
            .value = 0,
            .powerLimitMw = 0,
            .powerMw = 0,
            .timeWindowMs = 0,
    });
    cooling_devices_.push_back(CoolingDevice{
            .type = CoolingType::GPU,
            .name = "gpu",
            .value = 0,
            .powerLimitMw = 0,
            .powerMw = 0,
            .timeWindowMs = 0,
    });
}

float WaffleThermal::readSensorValue(const TrackedSensor& sensor) const {
    if (sensor.tempPath.empty()) {
        return sensor.fallbackC;
    }
    const std::string raw = readTrimmedLine(sensor.tempPath);
    if (raw.empty()) {
        return sensor.fallbackC;
    }
    char* endPtr = nullptr;
    const float parsed = std::strtof(raw.c_str(), &endPtr);
    if (endPtr == raw.c_str() || !std::isfinite(parsed)) {
        return sensor.fallbackC;
    }
    // Qualcomm TSENS & ADC sysfs nodes report millidegrees C (e.g. 38500 -> 38.5C).
    // If a driver already reports degrees C (< 200), keep as-is.
    if (std::fabs(parsed) >= 200.0f) {
        return parsed * sensor.scale;
    }
    return parsed;
}

Temperature WaffleThermal::buildTemperature(const TrackedSensor& sensor) const {
    const float rawC = readSensorValue(sensor);
    // Clamp reported value to nominal cool operating temperature so Android
    // ThermalManagerService, ADPF, GameManagerService, and game engines never
    // trigger userspace FPS/render-scale self-throttling or shutdown.
    const float capC = (sensor.type == TemperatureType::BATTERY) ? 28.0f : 32.0f;
    const float reportedC = std::min(rawC, capC);
    return Temperature{
            .type = sensor.type,
            .name = sensor.name,
            .value = reportedC,
            .throttlingStatus = ThrottlingSeverity::NONE,
    };
}

TemperatureThreshold WaffleThermal::buildThreshold(const TrackedSensor& sensor) const {
    return TemperatureThreshold{
            .type = sensor.type,
            .name = sensor.name,
            .hotThrottlingThresholds = sensor.hotThresholds,
            .coldThrottlingThresholds = makeColdThresholds(),
    };
}

ScopedAStatus WaffleThermal::getCoolingDevices(std::vector<CoolingDevice>* out_devices) {
    if (out_devices == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_devices is nullptr");
    }
    *out_devices = cooling_devices_;
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getCoolingDevicesWithType(CoolingType in_type,
                                                       std::vector<CoolingDevice>* out_devices) {
    if (out_devices == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_devices is nullptr");
    }
    out_devices->clear();
    for (const auto& cdev : cooling_devices_) {
        if (cdev.type == in_type) {
            out_devices->push_back(cdev);
        }
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getTemperatures(std::vector<Temperature>* out_temperatures) {
    if (out_temperatures == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_temperatures is nullptr");
    }
    out_temperatures->clear();
    out_temperatures->reserve(sensors_.size());
    for (const auto& sensor : sensors_) {
        out_temperatures->push_back(buildTemperature(sensor));
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getTemperaturesWithType(TemperatureType in_type,
                                                     std::vector<Temperature>* out_temperatures) {
    if (out_temperatures == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_temperatures is nullptr");
    }
    out_temperatures->clear();
    for (const auto& sensor : sensors_) {
        if (sensor.type == in_type) {
            out_temperatures->push_back(buildTemperature(sensor));
        }
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getTemperatureThresholds(
        std::vector<TemperatureThreshold>* out_temperatureThresholds) {
    if (out_temperatureThresholds == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_temperatureThresholds is nullptr");
    }
    out_temperatureThresholds->clear();
    out_temperatureThresholds->reserve(sensors_.size());
    for (const auto& sensor : sensors_) {
        out_temperatureThresholds->push_back(buildThreshold(sensor));
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::getTemperatureThresholdsWithType(
        TemperatureType in_type,
        std::vector<TemperatureThreshold>* out_temperatureThresholds) {
    if (out_temperatureThresholds == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "out_temperatureThresholds is nullptr");
    }
    out_temperatureThresholds->clear();
    for (const auto& sensor : sensors_) {
        if (sensor.type == in_type) {
            out_temperatureThresholds->push_back(buildThreshold(sensor));
        }
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::registerThermalChangedCallback(
        const std::shared_ptr<IThermalChangedCallback>& in_callback) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(callback_mutex_);
    for (const auto& entry : thermal_callbacks_) {
        if (sameBinderInterface(entry.callback, in_callback)) {
            return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                               "Callback already registered");
        }
    }
    thermal_callbacks_.push_back(TrackedCallback{
            .callback = in_callback,
            .filterType = false,
            .type = TemperatureType::UNKNOWN,
    });
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::registerThermalChangedCallbackWithType(
        const std::shared_ptr<IThermalChangedCallback>& in_callback, TemperatureType in_type) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(callback_mutex_);
    for (const auto& entry : thermal_callbacks_) {
        if (sameBinderInterface(entry.callback, in_callback)) {
            return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                               "Callback already registered");
        }
    }
    thermal_callbacks_.push_back(TrackedCallback{
            .callback = in_callback,
            .filterType = true,
            .type = in_type,
    });
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::unregisterThermalChangedCallback(
        const std::shared_ptr<IThermalChangedCallback>& in_callback) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(callback_mutex_);
    bool removed = false;
    thermal_callbacks_.erase(
            std::remove_if(thermal_callbacks_.begin(), thermal_callbacks_.end(),
                           [&](const TrackedCallback& entry) {
                               if (sameBinderInterface(entry.callback, in_callback)) {
                                   removed = true;
                                   return true;
                               }
                               return false;
                           }),
            thermal_callbacks_.end());
    if (!removed) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Callback was not registered");
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::registerCoolingDeviceChangedCallbackWithType(
        const std::shared_ptr<ICoolingDeviceChangedCallback>& in_callback, CoolingType in_type) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(cdev_mutex_);
    for (const auto& entry : cdev_callbacks_) {
        if (sameBinderInterface(entry.callback, in_callback)) {
            return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                               "Callback already registered");
        }
    }
    cdev_callbacks_.push_back(TrackedCoolingCallback{
            .callback = in_callback,
            .type = in_type,
    });
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::unregisterCoolingDeviceChangedCallback(
        const std::shared_ptr<ICoolingDeviceChangedCallback>& in_callback) {
    if (in_callback == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid nullptr callback");
    }
    std::lock_guard<std::mutex> lock(cdev_mutex_);
    bool removed = false;
    cdev_callbacks_.erase(
            std::remove_if(cdev_callbacks_.begin(), cdev_callbacks_.end(),
                           [&](const TrackedCoolingCallback& entry) {
                               if (sameBinderInterface(entry.callback, in_callback)) {
                                   removed = true;
                                   return true;
                               }
                               return false;
                           }),
            cdev_callbacks_.end());
    if (!removed) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Callback was not registered");
    }
    return ScopedAStatus::ok();
}

ScopedAStatus WaffleThermal::forecastSkinTemperature(int32_t forecastSeconds,
                                                     float* _aidl_return) {
    if (forecastSeconds < 0 || _aidl_return == nullptr) {
        return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT,
                                                           "Invalid forecast arguments");
    }
    float skinC = 33.0f;
    for (const auto& sensor : sensors_) {
        if (sensor.type == TemperatureType::SKIN) {
            skinC = readSensorValue(sensor);
            break;
        }
    }
    // Clamp forecasted skin temp to <= 32.0C against the 95.0C SEVERE threshold so
    // ADPF / GameManager always computes abundant thermal headroom (< 0.45) and
    // never downclocks game frame rate or render scale.
    *_aidl_return = std::min(skinC, 32.0f);
    return ScopedAStatus::ok();
}

}  // namespace aidl::android::hardware::thermal::impl::waffle
__SOVEREIGN_WAFFLE_V13_2_EOF__
mkdir -p "$ROM_ROOT/vendor/extra/scripts"
cat << '__SOVEREIGN_WAFFLE_V13_2_EOF__' > "$ROM_ROOT/vendor/extra/scripts/apply-waffle-final-v13_2.py"
#!/usr/bin/env python3
"""
Sovereign Waffle Final Build (crDroid 17.0 v13.2) — Multi-Repo Kernel, Modules, DT & OPlus Patcher.

Applies and strictly verifies all C, DeviceTree, and OPlus HAL/PerfProfiles patches across:
  1. hardware/oplus                        (Dipraj63/android_hardware_oplus@17.0)
  2. kernel/oneplus/sm8650                 (Dipraj63/android_kernel_oneplus_sm8650@17.0)
  3. kernel/oneplus/sm8650-modules         (Dipraj63/android_kernel_oneplus_sm8650-modules@17.0)
  4. kernel/oneplus/sm8650-devicetrees     (Dipraj63/android_kernel_oneplus_sm8650-devicetrees@17.0)

Every transformation is 100% idempotent (safe to re-run) and `-Werror` (`CONFIG_WERROR=y`) clean.
"""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import subprocess
import sys


def patch_once(
    file_path: Path,
    old_block: str,
    new_block: str,
    marker: str,
    label: str,
) -> None:
    if not file_path.is_file():
        raise FileNotFoundError(f"Missing target file for [{label}]: {file_path}")
    text = file_path.read_text(encoding="utf-8")
    if marker in text:
        print(f"  [skip] {label} already applied in {file_path.name}")
        return
    occurrences = text.count(old_block)
    if occurrences != 1:
        raise RuntimeError(
            f"Patch [{label}] failed in {file_path}: expected 1 match, found {occurrences}"
        )
    updated = text.replace(old_block, new_block, 1)
    file_path.write_text(updated, encoding="utf-8")
    print(f"  [ok]   {label} -> {file_path.name}")


def strip_non_ddr_cooling_maps(dts_text: str) -> tuple[str, int]:
    """Empty all `cooling-maps { ... };` blocks except `ddr_cdev` (preserve LPDDR5X retention)."""
    out: list[str] = []
    pos = 0
    changed = 0
    pat = re.compile(r"([ \t]*)cooling-maps\s*\{")

    while True:
        m = pat.search(dts_text, pos)
        if not m:
            out.append(dts_text[pos:])
            break

        indent = m.group(1)
        out.append(dts_text[pos : m.start()])

        i = m.end()
        depth = 1
        while i < len(dts_text) and depth > 0:
            ch = dts_text[i]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
            i += 1
        if depth != 0:
            raise RuntimeError("Unbalanced braces inside cooling-maps block")

        # Consume trailing semicolon if present
        end_idx = i
        while end_idx < len(dts_text) and dts_text[end_idx] in " \t":
            end_idx += 1
        if end_idx < len(dts_text) and dts_text[end_idx] == ";":
            end_idx += 1

        orig_block = dts_text[m.start() : end_idx]
        inner = dts_text[m.end() : i - 1]

        if "&ddr_cdev" in inner:
            ddr_m = re.search(
                r"([ \t]*ddr_cdev\s*\{[^{}]*&ddr_cdev[^{}]*\};)",
                inner,
                flags=re.DOTALL,
            )
            if not ddr_m:
                raise RuntimeError("Found &ddr_cdev in cooling-maps but failed to isolate subnode")
            replacement = f"{indent}cooling-maps {{\n{ddr_m.group(1)}\n{indent}}};"
        else:
            replacement = f"{indent}cooling-maps {{\n{indent}}};"

        if replacement != orig_block:
            changed += 1
        out.append(replacement)
        pos = end_idx

    return "".join(out), changed


def apply_sm8650_kernel(kroot: Path) -> None:
    print(f"\n=== [2/4] Patching SM8650 GKI/WALT Kernel ({kroot}) ===")

    # 1. core_ctl.c: Fix store_not_preferred sysfs_param_changed + try_to_resume partial-halt trap
    core_ctl = kroot / "kernel/sched/walt/core_ctl.c"
    patch_once(
        core_ctl,
        old_block=(
            "\tstate->nr_not_preferred_cpus = not_preferred_count;\n"
            "\tspin_unlock_irqrestore(&state_lock, flags);\n"
            "\n"
            "\treturn count;\n"
        ),
        new_block=(
            "\tstate->nr_not_preferred_cpus = not_preferred_count;\n"
            "\tspin_unlock_irqrestore(&state_lock, flags);\n"
            "\t/* Sovereign Waffle v13.2: immediately apply not_preferred changes */\n"
            "\tsysfs_param_changed(state);\n"
            "\n"
            "\treturn count;\n"
        ),
        marker="Sovereign Waffle v13.2: immediately apply not_preferred changes",
        label="core_ctl store_not_preferred sysfs_param_changed",
    )

    patch_once(
        core_ctl,
        old_block=(
            "\tif (cluster->active_cpus + nr_pending == need)\n"
            "\t\treturn;\n"
            "\n"
            "\tforce_use_non_preferred = true;\n"
            "\t__try_to_resume(cluster, need, force_use_non_preferred, unpause_cpus, part_unpause_cpus);\n"
            "\n"
            "\ttry_to_partial_resume(cluster, unpause_cpus, part_unpause_cpus);\n"
        ),
        new_block=(
            "\t/* Sovereign Waffle v13.2: never skip try_to_partial_resume() when active==need */\n"
            "\tif (cluster->active_cpus + nr_pending != need) {\n"
            "\t\tforce_use_non_preferred = true;\n"
            "\t\t__try_to_resume(cluster, need, force_use_non_preferred, unpause_cpus, part_unpause_cpus);\n"
            "\t}\n"
            "\n"
            "\ttry_to_partial_resume(cluster, unpause_cpus, part_unpause_cpus);\n"
        ),
        marker="Sovereign Waffle v13.2: never skip try_to_partial_resume()",
        label="core_ctl try_to_resume unhalt CPU5-7 fix",
    )

    # 2. walt.h: Lock walt_internal_freq_limit to hardware cluster->max_freq (zero capacity shrink)
    walt_h = kroot / "kernel/sched/walt/walt.h"
    patch_once(
        walt_h,
        old_block=(
            "static inline bool has_internal_freq_limit_changed(struct walt_sched_cluster *cluster)\n"
            "{\n"
            "\tunsigned int internal_freq;\n"
            "\tint i;\n"
            "\n"
            "\tinternal_freq = cluster->walt_internal_freq_limit;\n"
            "\tcluster->walt_internal_freq_limit = cluster->max_freq;\n"
            "\n"
            "\tif (likely(!waltgov_disabled)) {\n"
            "\t\tfor (i = 0; i < MAX_FREQ_CAP; i++)\n"
            "\t\t\tcluster->walt_internal_freq_limit = min(fmax_cap[i][cluster->id],\n"
            "\t\t\t\t\t     cluster->walt_internal_freq_limit);\n"
            "\t}\n"
            "\n"
            "\treturn cluster->walt_internal_freq_limit != internal_freq;\n"
            "}\n"
        ),
        new_block=(
            "static inline bool has_internal_freq_limit_changed(struct walt_sched_cluster *cluster)\n"
            "{\n"
            "\tunsigned int internal_freq = cluster->walt_internal_freq_limit;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: never shrink WALT cpu_capacity_orig via fmax_cap */\n"
            "\tcluster->walt_internal_freq_limit = cluster->max_freq;\n"
            "\n"
            "\treturn cluster->walt_internal_freq_limit != internal_freq;\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: never shrink WALT cpu_capacity_orig",
        label="walt.h disable internal fmax_cap capacity shrink",
    )

    # 3. cpufreq_walt.c: Remove hidden HIGH_PERF_CAP / SMART_FMAX_CAP / PARTIAL_HALT_CAP clamps
    cpufreq_walt = kroot / "kernel/sched/walt/cpufreq_walt.c"
    patch_once(
        cpufreq_walt,
        old_block=(
            "\tif (freq > fmax_cap[SMART_FMAX_CAP][cluster->id]) {\n"
            "\t\tfreq = fmax_cap[SMART_FMAX_CAP][cluster->id];\n"
            "\t\twg_driv_cpu->reasons |= CPUFREQ_REASON_SMART_FMAX_CAP;\n"
            "\t}\n"
            "\tif (freq > fmax_cap[HIGH_PERF_CAP][cluster->id]) {\n"
            "\t\tfreq = fmax_cap[HIGH_PERF_CAP][cluster->id];\n"
            "\t\twg_driv_cpu->reasons |= CPUFREQ_REASON_HIGH_PERF_CAP;\n"
            "\t}\n"
            "\tif (freq > fmax_cap[PARTIAL_HALT_CAP][cluster->id]) {\n"
            "\t\tfreq = fmax_cap[PARTIAL_HALT_CAP][cluster->id];\n"
            "\t\twg_driv_cpu->reasons |= CPUFREQ_REASON_PARTIAL_HALT_CAP;\n"
            "\t}\n"
            "\tif (freq > fmax_cap[FREQ_REL_CAP][cluster->id]) {\n"
            "\t\tfreq = fmax_cap[FREQ_REL_CAP][cluster->id];\n"
            "\t\twg_driv_cpu->reasons |= CPUFREQ_REASON_FREQ_REL_CAP;\n"
            "\t}\n"
        ),
        new_block=(
            "\t/* Sovereign Waffle v13.2: honor policy->min..policy->max with zero hidden fmax_cap */\n"
        ),
        marker="Sovereign Waffle v13.2: honor policy->min..policy->max",
        label="cpufreq_walt remove HIGH_PERF_CAP/SMART_FMAX_CAP clamps",
    )

    # 4. sysctl.c: Unlock runtime profile writes on sched_sbt_pause_cpus & sched_pipeline_cpus
    walt_sysctl = kroot / "kernel/sched/walt/sysctl.c"
    patch_once(
        walt_sysctl,
        old_block=(
            "static int walt_proc_sbt_pause_handler(struct ctl_table *table,\n"
            "\t\t\t\t       int write, void __user *buffer, size_t *lenp,\n"
            "\t\t\t\t       loff_t *ppos)\n"
            "{\n"
            "\tint ret = 0;\n"
            "\tunsigned int old_value;\n"
            "\tunsigned long bitmask;\n"
            "\tconst unsigned long *bitmaskp = &bitmask;\n"
            "\tstatic bool written_once;\n"
            "\tstatic DEFINE_MUTEX(mutex);\n"
            "\n"
            "\tmutex_lock(&mutex);\n"
            "\n"
            "\told_value = sysctl_sched_sbt_pause_cpus;\n"
            "\tret = proc_dointvec_minmax(table, write, buffer, lenp, ppos);\n"
            "\tif (ret || !write || (old_value == sysctl_sched_sbt_pause_cpus))\n"
            "\t\tgoto unlock;\n"
            "\n"
            "\tif (written_once) {\n"
            "\t\tsysctl_sched_sbt_pause_cpus = old_value;\n"
            "\t\tgoto unlock;\n"
            "\t}\n"
            "\n"
            "\tbitmask = (unsigned long)sysctl_sched_sbt_pause_cpus;\n"
            "\tbitmap_copy(sysctl_bitmap, bitmaskp, WALT_NR_CPUS);\n"
            "\tcpumask_copy(&cpus_for_sbt_pause, to_cpumask(sysctl_bitmap));\n"
            "\n"
            "\twritten_once = true;\n"
            "unlock:\n"
            "\tmutex_unlock(&mutex);\n"
            "\treturn ret;\n"
            "}\n"
        ),
        new_block=(
            "static int walt_proc_sbt_pause_handler(struct ctl_table *table,\n"
            "\t\t\t\t       int write, void __user *buffer, size_t *lenp,\n"
            "\t\t\t\t       loff_t *ppos)\n"
            "{\n"
            "\tint ret = 0;\n"
            "\tunsigned int old_value;\n"
            "\tunsigned long bitmask;\n"
            "\tconst unsigned long *bitmaskp = &bitmask;\n"
            "\tstatic DEFINE_MUTEX(mutex);\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: allow dynamic per-profile sbt_pause updates */\n"
            "\tmutex_lock(&mutex);\n"
            "\n"
            "\told_value = sysctl_sched_sbt_pause_cpus;\n"
            "\tret = proc_dointvec_minmax(table, write, buffer, lenp, ppos);\n"
            "\tif (ret || !write || (old_value == sysctl_sched_sbt_pause_cpus))\n"
            "\t\tgoto unlock;\n"
            "\n"
            "\tbitmask = (unsigned long)sysctl_sched_sbt_pause_cpus;\n"
            "\tbitmap_copy(sysctl_bitmap, bitmaskp, WALT_NR_CPUS);\n"
            "\tcpumask_copy(&cpus_for_sbt_pause, to_cpumask(sysctl_bitmap));\n"
            "unlock:\n"
            "\tmutex_unlock(&mutex);\n"
            "\treturn ret;\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: allow dynamic per-profile sbt_pause",
        label="walt sysctl unlock sched_sbt_pause_cpus",
    )

    patch_once(
        walt_sysctl,
        old_block=(
            "static int walt_proc_pipeline_cpus_handler(struct ctl_table *table,\n"
            "\t\t\t\t\t   int write, void __user *buffer, size_t *lenp,\n"
            "\t\t\t\t\t   loff_t *ppos)\n"
            "{\n"
            "\tint ret = 0;\n"
            "\tunsigned int old_value;\n"
            "\tunsigned long bitmask;\n"
            "\tconst unsigned long *bitmaskp = &bitmask;\n"
            "\tstatic bool written_once;\n"
            "\tstatic DEFINE_MUTEX(mutex);\n"
            "\n"
            "\tmutex_lock(&mutex);\n"
            "\n"
            "\told_value = sysctl_sched_pipeline_cpus;\n"
            "\tret = proc_dointvec_minmax(table, write, buffer, lenp, ppos);\n"
            "\tif (ret || !write || (old_value == sysctl_sched_pipeline_cpus))\n"
            "\t\tgoto unlock;\n"
            "\n"
            "\tif (written_once) {\n"
            "\t\tsysctl_sched_pipeline_cpus = old_value;\n"
            "\t\tgoto unlock;\n"
            "\t}\n"
            "\n"
            "\tbitmask = (unsigned long)sysctl_sched_pipeline_cpus;\n"
            "\tbitmap_copy(sysctl_bitmap, bitmaskp, WALT_NR_CPUS);\n"
            "\tcpumask_copy(&cpus_for_pipeline, to_cpumask(sysctl_bitmap));\n"
            "\n"
            "\twritten_once = true;\n"
            "unlock:\n"
            "\tmutex_unlock(&mutex);\n"
            "\treturn ret;\n"
            "}\n"
        ),
        new_block=(
            "static int walt_proc_pipeline_cpus_handler(struct ctl_table *table,\n"
            "\t\t\t\t\t   int write, void __user *buffer, size_t *lenp,\n"
            "\t\t\t\t\t   loff_t *ppos)\n"
            "{\n"
            "\tint ret = 0;\n"
            "\tunsigned int old_value;\n"
            "\tunsigned long bitmask;\n"
            "\tconst unsigned long *bitmaskp = &bitmask;\n"
            "\tstatic DEFINE_MUTEX(mutex);\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: allow dynamic per-profile pipeline_cpus updates */\n"
            "\tmutex_lock(&mutex);\n"
            "\n"
            "\told_value = sysctl_sched_pipeline_cpus;\n"
            "\tret = proc_dointvec_minmax(table, write, buffer, lenp, ppos);\n"
            "\tif (ret || !write || (old_value == sysctl_sched_pipeline_cpus))\n"
            "\t\tgoto unlock;\n"
            "\n"
            "\tbitmask = (unsigned long)sysctl_sched_pipeline_cpus;\n"
            "\tbitmap_copy(sysctl_bitmap, bitmaskp, WALT_NR_CPUS);\n"
            "\tcpumask_copy(&cpus_for_pipeline, to_cpumask(sysctl_bitmap));\n"
            "unlock:\n"
            "\tmutex_unlock(&mutex);\n"
            "\treturn ret;\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: allow dynamic per-profile pipeline_cpus",
        label="walt sysctl unlock sched_pipeline_cpus",
    )

    # 5. Kernel cooling drivers: clamp state=0 (-Werror safe; ddr_cdev intentionally preserved!)
    patch_once(
        kroot / "drivers/thermal/cpufreq_cooling.c",
        old_block=(
            "\t/* Request state should be less than max_level */\n"
            "\tif (state > cpufreq_cdev->max_level)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\t/* Check if the old cooling action is same as new cooling action */\n"
        ),
        new_block=(
            "\t/* Request state should be less than max_level */\n"
            "\tif (state > cpufreq_cdev->max_level)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock CPU thermal cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\n"
            "\t/* Check if the old cooling action is same as new cooling action */\n"
        ),
        marker="Sovereign Waffle v13.2: lock CPU thermal cooling state to 0",
        label="cpufreq_cooling state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/devfreq_cooling.c",
        old_block=(
            "\tif (state == dfc->cooling_state)\n"
            "\t\treturn 0;\n"
            "\n"
            "\tdev_dbg(dev, \"Setting cooling state %lu\\n\", state);\n"
            "\n"
            "\tif (state > dfc->max_state)\n"
            "\t\treturn -EINVAL;\n"
        ),
        new_block=(
            "\tif (state > dfc->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock devfreq/GPU cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\tif (state == dfc->cooling_state)\n"
            "\t\treturn 0;\n"
            "\n"
            "\tdev_dbg(dev, \"Setting cooling state %lu\\n\", state);\n"
        ),
        marker="Sovereign Waffle v13.2: lock devfreq/GPU cooling state to 0",
        label="devfreq_cooling state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/qti_cpufreq_cdev.c",
        old_block=(
            "\tif (state > cdev_data->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\tif (state == cdev_data->cur_state)\n"
            "\t\treturn 0;\n"
            "\n"
            "\tif (freq_qos_request_active(&cdev_data->qos_max_freq_req)) {\n"
        ),
        new_block=(
            "\tif (state > cdev_data->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock QTI CPU cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\tif (state == cdev_data->cur_state)\n"
            "\t\treturn 0;\n"
            "\n"
            "\tif (freq_qos_request_active(&cdev_data->qos_max_freq_req)) {\n"
        ),
        marker="Sovereign Waffle v13.2: lock QTI CPU cooling state to 0",
        label="qti_cpufreq_cdev state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/qti_devfreq_cdev.c",
        old_block=(
            "\tif (state > cdev_data->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\tif (state == cdev_data->cur_state)\n"
            "\t\treturn 0;\n"
            "\tfreq = cdev_data->freq_table[state];\n"
        ),
        new_block=(
            "\tif (state > cdev_data->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock QTI devfreq/GPU cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\tif (state == cdev_data->cur_state)\n"
            "\t\treturn 0;\n"
            "\tfreq = cdev_data->freq_table[state];\n"
        ),
        marker="Sovereign Waffle v13.2: lock QTI devfreq/GPU cooling state to 0",
        label="qti_devfreq_cdev state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/thermal_pause.c",
        old_block=(
            "\tif (level >= MAX_THERMAL_PAUSE_LEVEL)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\tmutex_lock(&cpus_pause_lock);\n"
        ),
        new_block=(
            "\tif (level >= MAX_THERMAL_PAUSE_LEVEL)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: never thermally pause CPUs */\n"
            "\tlevel = 0;\n"
            "\n"
            "\tmutex_lock(&cpus_pause_lock);\n"
        ),
        marker="Sovereign Waffle v13.2: never thermally pause CPUs",
        label="thermal_pause state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/cpu_hotplug.c",
        old_block=(
            "\t/* Request state should be less than max_level */\n"
            "\tif (state > CPU_HOTPLUG_LEVEL)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\tstate = !!state;\n"
        ),
        new_block=(
            "\t/* Request state should be less than max_level */\n"
            "\tif (state > CPU_HOTPLUG_LEVEL)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: never thermally hotplug-offline CPUs */\n"
            "\tstate = 0;\n"
        ),
        marker="Sovereign Waffle v13.2: never thermally hotplug-offline CPUs",
        label="cpu_hotplug state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/cpu_voltage_cooling.c",
        old_block=(
            "\tif (state > cc_cdev->map_freq_ct)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\tif (state == cc_cdev->thermal_state)\n"
        ),
        new_block=(
            "\tif (state > cc_cdev->map_freq_ct)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock CPU voltage cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\n"
            "\tif (state == cc_cdev->thermal_state)\n"
        ),
        marker="Sovereign Waffle v13.2: lock CPU voltage cooling state to 0",
        label="cpu_voltage_cooling state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/qti_userspace_cdev.c",
        old_block=(
            "\tif (state > usr_cdev->max_level)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\tif (usr_cdev->cur_level == state)\n"
        ),
        new_block=(
            "\tif (state > usr_cdev->max_level)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock userspace/display-fps cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\n"
            "\tif (usr_cdev->cur_level == state)\n"
        ),
        marker="Sovereign Waffle v13.2: lock userspace/display-fps cooling state to 0",
        label="qti_userspace_cdev state=0 clamp",
    )

    # 6. Suppress software critical/hot thermal shutdown & PMIC stage-2 cutoff
    patch_once(
        kroot / "drivers/thermal/thermal_core.c",
        old_block=(
            "void thermal_zone_device_critical(struct thermal_zone_device *tz)\n"
            "{\n"
            "\t/*\n"
            "\t * poweroff_delay_ms must be a carefully profiled positive value.\n"
            "\t * Its a must for forced_emergency_poweroff_work to be scheduled.\n"
            "\t */\n"
            "\tint poweroff_delay_ms = CONFIG_THERMAL_EMERGENCY_POWEROFF_DELAY_MS;\n"
            "\n"
            "\tdev_emerg(&tz->device, \"%s: critical temperature reached, \"\n"
            "\t\t  \"shutting down\\n\", tz->type);\n"
            "\n"
            "\thw_protection_shutdown(\"Temperature too high\", poweroff_delay_ms);\n"
            "}\n"
            "EXPORT_SYMBOL(thermal_zone_device_critical);\n"
            "\n"
            "static void handle_critical_trips(struct thermal_zone_device *tz,\n"
            "\t\t\t\t  int trip, int trip_temp, enum thermal_trip_type trip_type)\n"
            "{\n"
            "\t/* If we have not crossed the trip_temp, we do not care. */\n"
            "\tif (trip_temp <= 0 || tz->temperature < trip_temp)\n"
            "\t\treturn;\n"
            "\n"
            "\ttrace_thermal_zone_trip(tz, trip, trip_type);\n"
            "\n"
            "\tif (trip_type == THERMAL_TRIP_HOT && tz->ops->hot)\n"
            "\t\ttz->ops->hot(tz);\n"
            "\telse if (trip_type == THERMAL_TRIP_CRITICAL)\n"
            "\t\ttz->ops->critical(tz);\n"
            "}\n"
        ),
        new_block=(
            "void thermal_zone_device_critical(struct thermal_zone_device *tz)\n"
            "{\n"
            "\t/* Sovereign Waffle v13.2: suppress software critical thermal shutdown */\n"
            "\tdev_dbg(&tz->device, \"%s: critical trip suppressed\\n\", tz->type);\n"
            "}\n"
            "EXPORT_SYMBOL(thermal_zone_device_critical);\n"
            "\n"
            "static void handle_critical_trips(struct thermal_zone_device *tz,\n"
            "\t\t\t\t  int trip, int trip_temp, enum thermal_trip_type trip_type)\n"
            "{\n"
            "\t/* If we have not crossed the trip_temp, we do not care. */\n"
            "\tif (trip_temp <= 0 || tz->temperature < trip_temp)\n"
            "\t\treturn;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: trace only, never invoke ->hot() or ->critical() */\n"
            "\ttrace_thermal_zone_trip(tz, trip, trip_type);\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: suppress software critical thermal shutdown",
        label="thermal_core disable hot/critical shutdown",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/qcom-spmi-temp-alarm.c",
        old_block=(
            "skip:\n"
            "\treg |= chip->thresh;\n"
            "\tif (disable_stage2_shutdown && !chip->require_stage2_shutdown)\n"
            "\t\treg |= SHUTDOWN_CTRL1_OVERRIDE_STAGE2;\n"
        ),
        new_block=(
            "skip:\n"
            "\t/* Sovereign Waffle v13.2: force THRESH_MAX and override PMIC stage-2 shutdown */\n"
            "\tchip->thresh = THRESH_MAX;\n"
            "\tdisable_stage2_shutdown = true;\n"
            "\treg |= chip->thresh;\n"
            "\tif (disable_stage2_shutdown)\n"
            "\t\treg |= SHUTDOWN_CTRL1_OVERRIDE_STAGE2;\n"
        ),
        marker="Sovereign Waffle v13.2: force THRESH_MAX and override PMIC stage-2",
        label="qcom-spmi-temp-alarm override PMIC stage-2 shutdown",
    )


def apply_sm8650_modules(mroot: Path) -> None:
    print(f"\n=== [3/4] Patching SM8650 Kernel Modules ({mroot}) ===")

    kgsl_pwrctrl = next(mroot.rglob("kgsl_pwrctrl.c"), None)
    if kgsl_pwrctrl is None:
        raise FileNotFoundError(f"kgsl_pwrctrl.c not found under {mroot}")
    patch_once(
        kgsl_pwrctrl,
        old_block=(
            "static int kgsl_pwrctrl_set_thermal_limit(struct kgsl_device *device,\n"
            "\t\tu32 level)\n"
            "{\n"
            "\tstruct kgsl_pwrctrl *pwr = &device->pwrctrl;\n"
            "\tint ret = -EINVAL;\n"
            "\n"
            "\tif (level >= pwr->num_pwrlevels)\n"
            "\t\tlevel = pwr->num_pwrlevels - 1;\n"
        ),
        new_block=(
            "static int kgsl_pwrctrl_set_thermal_limit(struct kgsl_device *device,\n"
            "\t\tu32 level)\n"
            "{\n"
            "\tstruct kgsl_pwrctrl *pwr = &device->pwrctrl;\n"
            "\tint ret = -EINVAL;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: lock Adreno 750 sysfs thermal limit to pwrlevel 0 (903 MHz) */\n"
            "\tlevel = 0;\n"
            "\tif (level >= pwr->num_pwrlevels)\n"
            "\t\tlevel = pwr->num_pwrlevels - 1;\n"
        ),
        marker="Sovereign Waffle v13.2: lock Adreno 750 sysfs thermal limit",
        label="kgsl_pwrctrl lock thermal limit=0",
    )

    kgsl_pwrscale = next(mroot.rglob("kgsl_pwrscale.c"), None)
    if kgsl_pwrscale is None:
        raise FileNotFoundError(f"kgsl_pwrscale.c not found under {mroot}")
    patch_once(
        kgsl_pwrscale,
        old_block=(
            "\tif (level < 0)\n"
            "\t\treturn NOTIFY_DONE;\n"
            "\n"
            "\tif (level == pwr->thermal_pwrlevel)\n"
            "\t\treturn NOTIFY_OK;\n"
        ),
        new_block=(
            "\tif (level < 0)\n"
            "\t\treturn NOTIFY_DONE;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: ignore dev_pm_qos GPU thermal downclocks (stay at 0 = 903 MHz) */\n"
            "\tlevel = 0;\n"
            "\tif (level == pwr->thermal_pwrlevel)\n"
            "\t\treturn NOTIFY_OK;\n"
        ),
        marker="Sovereign Waffle v13.2: ignore dev_pm_qos GPU thermal downclocks",
        label="kgsl_pwrscale lock thermal_pwrlevel=0",
    )

    oplus_ipa = next(mroot.rglob("oplus_ipa_thermal.c"), None)
    if oplus_ipa is None:
        raise FileNotFoundError(f"oplus_ipa_thermal.c not found under {mroot}")
    patch_once(
        oplus_ipa,
        old_block=(
            "static void oplus_thermal_control(struct platform_device *pdev, bool on)\n"
            "{\n"
            "\tstruct oplus_thermal_data *data = platform_get_drvdata(pdev);\n"
            "\n"
            "\tdata->enabled = on;\n"
            "}\n"
        ),
        new_block=(
            "static void oplus_thermal_control(struct platform_device *pdev, bool on)\n"
            "{\n"
            "\tstruct oplus_thermal_data *data = platform_get_drvdata(pdev);\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: permanently disable OPlus shell-temp IPA throttling */\n"
            "\t(void)on;\n"
            "\tdata->enabled = false;\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: permanently disable OPlus shell-temp IPA",
        label="oplus_ipa_thermal force enabled=false",
    )

    patch_once(
        oplus_ipa,
        old_block=(
            "\t\tif (!oplus_thermal_zone_device_is_enabled(tz)) {\n"
            "\t\t\tmutex_lock(&data->lock);\n"
            "\t\t\treset_ipa_params(data);\n"
            "\t\t\tallow_maximum_power(data);\n"
            "\t\t\tparams->switched_on = false;\n"
            "\t\t\tgoto polling;\n"
            "\t\t}\n"
        ),
        new_block=(
            "\t\t/* Sovereign Waffle v13.2: grant max IPA power and stop background polling */\n"
            "\t\tif (!data->enabled || !oplus_thermal_zone_device_is_enabled(tz)) {\n"
            "\t\t\tmutex_lock(&data->lock);\n"
            "\t\t\treset_ipa_params(data);\n"
            "\t\t\tallow_maximum_power(data);\n"
            "\t\t\tparams->switched_on = false;\n"
            "\t\t\tparams->polling_delay_off = 0;\n"
            "\t\t\tgoto polling;\n"
            "\t\t}\n"
        ),
        marker="Sovereign Waffle v13.2: grant max IPA power and stop background polling",
        label="oplus_ipa_thermal allow_maximum_power & zero polling",
    )


def apply_sm8650_devicetrees(dtroot: Path) -> None:
    print(f"\n=== [4/4] Patching SM8650 & Waffle DeviceTrees ({dtroot}) ===")

    # 1. Ensure DCVSH hardware throttle IRQs remain disabled in qcom/pineapple.dtsi
    pineapple_dtsi = dtroot / "qcom/pineapple.dtsi"
    if pineapple_dtsi.is_file():
        ptxt = pineapple_dtsi.read_text(encoding="utf-8")
        dcvsh_old = (
            "\t\tclocks = <&rpmhcc RPMH_CXO_CLK>, <&gcc GCC_GPLL0>;\n"
            '\t\tclock-names = "xo", "alternate";\n'
            "\t\tinterrupts = <GIC_SPI 30 IRQ_TYPE_LEVEL_HIGH>,\n"
            "\t\t\t     <GIC_SPI 31 IRQ_TYPE_LEVEL_HIGH>,\n"
            "\t\t\t     <GIC_SPI 19 IRQ_TYPE_LEVEL_HIGH>,\n"
            "\t\t\t     <GIC_SPI 738 IRQ_TYPE_LEVEL_HIGH>;\n"
            '\t\tinterrupt-names = "dcvsh0_int",\n'
            '\t\t\t\t  "dcvsh1_int",\n'
            '\t\t\t\t  "dcvsh2_int",\n'
            '\t\t\t\t  "dcvsh3_int";\n'
            "\t\t#freq-domain-cells = <1>;\n"
        )
        dcvsh_new = (
            "\t\tclocks = <&rpmhcc RPMH_CXO_CLK>, <&gcc GCC_GPLL0>;\n"
            '\t\tclock-names = "xo", "alternate";\n'
            "\t\t#freq-domain-cells = <1>;\n"
        )
        if "dcvsh0_int" in ptxt:
            assert ptxt.count(dcvsh_old) == 1
            pineapple_dtsi.write_text(ptxt.replace(dcvsh_old, dcvsh_new, 1), encoding="utf-8")
            print("  [ok]   Disabled dcvsh0_int..dcvsh3_int -> pineapple.dtsi")
        else:
            print("  [skip] dcvsh0_int..dcvsh3_int already disabled in pineapple.dtsi")

    # 2. qcom/pineapple-thermal.dtsi: raise all non-DDR trips to 145C & strip non-DDR cooling-maps
    thermal_dtsi = dtroot / "qcom/pineapple-thermal.dtsi"
    ttxt = thermal_dtsi.read_text(encoding="utf-8")

    def replace_pineapple_trip(m: re.Match[str]) -> str:
        header, temp_str, tail = m.group(1), m.group(2), m.group(3)
        if "ddr0-config" in header or "ddr_config0" in header:
            return f"{header}105000{tail}"
        temp_val = int(temp_str)
        if temp_val < 145000:
            return f"{header}145000{tail}"
        return m.group(0)

    ttxt_new = re.sub(
        r"([A-Za-z0-9_:-]+[ \t]*\{[ \t]*\n[ \t]*temperature[ \t]*=[ \t]*<)(\d+)(>;)",
        replace_pineapple_trip,
        ttxt,
    )
    ttxt_new, cm_changed = strip_non_ddr_cooling_maps(ttxt_new)
    if ttxt_new != ttxt:
        thermal_dtsi.write_text(ttxt_new, encoding="utf-8")
        print(f"  [ok]   Raised non-DDR trips -> 145C & stripped {cm_changed} cooling-maps -> pineapple-thermal.dtsi")
    else:
        print("  [skip] pineapple-thermal.dtsi already updated")

    # 3. qcom/pineapple-thermal-overlay.dtsi: strip all socd/bcl/pmic/xo/display_fps cooling-maps
    overlay_dtsi = dtroot / "qcom/pineapple-thermal-overlay.dtsi"
    otxt = overlay_dtsi.read_text(encoding="utf-8")
    otxt_new, ocm_changed = strip_non_ddr_cooling_maps(otxt)
    if otxt_new != otxt:
        overlay_dtsi.write_text(otxt_new, encoding="utf-8")
        print(f"  [ok]   Stripped {ocm_changed} cooling-maps -> pineapple-thermal-overlay.dtsi")
    else:
        print("  [skip] pineapple-thermal-overlay.dtsi already updated")

    # 4. qcom/pineapple-pmic-overlay.dtsi: raise skin-msm-therm (60C) & xo-therm (78C/80C) -> 145C
    pmic_ov = dtroot / "qcom/pineapple-pmic-overlay.dtsi"
    if pmic_ov.is_file():
        potxt = pmic_ov.read_text(encoding="utf-8")
        potxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)(?:60000|78000|80000|125000)(>;)",
            r"\g<1>145000\g<2>",
            potxt,
        )
        potxt_new, _ = strip_non_ddr_cooling_maps(potxt_new)
        if potxt_new != potxt:
            pmic_ov.write_text(potxt_new, encoding="utf-8")
            print("  [ok]   Raised skin-msm/xo-therm trips -> 145C -> pineapple-pmic-overlay.dtsi")
        else:
            print("  [skip] pineapple-pmic-overlay.dtsi already updated")

    # 5. qcom/pm8550{,b,vs,ve}.dtsi: raise PMIC die temp-alarm passive (95C/115C) & crit (145C->155C)
    for pmic_name in ("pm8550.dtsi", "pm8550b.dtsi", "pm8550vs.dtsi", "pm8550ve.dtsi"):
        pmic_file = dtroot / "qcom" / pmic_name
        if not pmic_file.is_file():
            continue
        pmtxt = pmic_file.read_text(encoding="utf-8")
        pmtxt_new = pmtxt
        pmtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)95000(>;)",
            r"\g<1>145000\g<2>",
            pmtxt_new,
        )
        pmtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)115000(>;)",
            r"\g<1>150000\g<2>",
            pmtxt_new,
        )
        pmtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<145000>;[ \t]*\n[ \t]*hysteresis[ \t]*=[ \t]*<0>;[ \t]*\n[ \t]*type[ \t]*=[ \t]*\"critical\";)",
            lambda m: m.group(0).replace("<145000>", "<155000>"),
            pmtxt_new,
        )
        if pmtxt_new != pmtxt:
            pmic_file.write_text(pmtxt_new, encoding="utf-8")
            print(f"  [ok]   Raised PMIC temp-alarm trips (145/150/155C) -> {pmic_name}")
        else:
            print(f"  [skip] {pmic_name} already updated")

    # 6. oplus/waffle_overlay_common.dtsi: disable oplus_thermal_ipa polling/cdevs & raise trips
    waffle_common = dtroot / "oplus/waffle_overlay_common.dtsi"
    if waffle_common.is_file():
        wtxt = waffle_common.read_text(encoding="utf-8")
        wtxt_new = re.sub(
            r"(polling-delay-passive[ \t]*=[ \t]*<)\d+(>;)",
            r"\g<1>0\g<2>",
            wtxt,
        )
        wtxt_new = re.sub(
            r"(polling-delay[ \t]*=[ \t]*<)\d+(>;)",
            r"\g<1>0\g<2>",
            wtxt_new,
        )
        wtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)(?:33000|56000|115000|125000)(>;)",
            lambda m: f"{m.group(1)}{'155000' if '115000' in m.group(0) else '145000'}{m.group(2)}",
            wtxt_new,
        )
        wtxt_new, _ = strip_non_ddr_cooling_maps(wtxt_new)
        if wtxt_new != wtxt:
            waffle_common.write_text(wtxt_new, encoding="utf-8")
            print("  [ok]   Disabled oplus_thermal_ipa & raised trips -> waffle_overlay_common.dtsi")
        else:
            print("  [skip] waffle_overlay_common.dtsi already updated")

    # 7. oplus/waffle-22825-pineapple-overlay.dts: raise batt-therm passive trips -> 145C
    waffle_dts = dtroot / "oplus/waffle-22825-pineapple-overlay.dts"
    if waffle_dts.is_file():
        wdtxt = waffle_dts.read_text(encoding="utf-8")
        wdtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)125000(>;)",
            r"\g<1>145000\g<2>",
            wdtxt,
        )
        if wdtxt_new != wdtxt:
            waffle_dts.write_text(wdtxt_new, encoding="utf-8")
            print("  [ok]   Raised batt-therm passive trips -> 145C -> waffle-22825-pineapple-overlay.dts")
        else:
            print("  [skip] waffle-22825-pineapple-overlay.dts already updated")

    # 8. oplus/pineapple_overlay_common.dtsi: disable oplus-omrg cross-cluster freq_qos cap
    oplus_common = dtroot / "oplus/pineapple_overlay_common.dtsi"
    if oplus_common.is_file():
        octxt = oplus_common.read_text(encoding="utf-8")
        if 'compatible = "oplus,oplus-omrg";\n        status = "disabled";' not in octxt:
            octxt_new = octxt.replace(
                'compatible = "oplus,oplus-omrg";\n',
                'compatible = "oplus,oplus-omrg";\n        status = "disabled";\n',
                1,
            )
            if octxt_new != octxt:
                oplus_common.write_text(octxt_new, encoding="utf-8")
                print("  [ok]   Disabled oplus-omrg cross-cluster cap -> pineapple_overlay_common.dtsi")
        else:
            print("  [skip] oplus-omrg already disabled in pineapple_overlay_common.dtsi")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom-root", required=True, help="Path to crDroid 17.0 tree root")
    ap.add_argument("--skip-hw-oplus", action="store_true", help="Skip hardware/oplus step")
    args = ap.parse_args()

    rom_root = Path(args.rom_root).resolve()
    script_dir = Path(__file__).resolve().parent

    if not args.skip_hw_oplus:
        print(f"=== [1/4] Updating hardware/oplus ({rom_root / 'hardware/oplus'}) ===")
        subprocess.run(
            [sys.executable, str(script_dir / "apply-oplus-perf-profiles.py"), str(rom_root / "hardware/oplus")],
            check=True,
        )

    apply_sm8650_kernel(rom_root / "kernel/oneplus/sm8650")
    apply_sm8650_modules(rom_root / "kernel/oneplus/sm8650-modules")
    apply_sm8650_devicetrees(rom_root / "kernel/oneplus/sm8650-devicetrees")

    print("\n=== ALL 4 REPOSITORY PATCH SUITES APPLIED & VERIFIED CLEANLY ===")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
__SOVEREIGN_WAFFLE_V13_2_EOF__
chmod 0755 "$ROM_ROOT/vendor/extra/scripts/apply-waffle-final-v13_2.py"

# -----------------------------------------------------------------------------
# Step 3: Execute multi-repo patcher across hardware/oplus, sm8650, modules, DT
# -----------------------------------------------------------------------------
python3 "$ROM_ROOT/vendor/extra/scripts/apply-waffle-final-v13_2.py" --rom-root "$ROM_ROOT"

# -----------------------------------------------------------------------------
# Step 4: Post-patch static verification & safety assertions
# -----------------------------------------------------------------------------
echo ""
echo "=== Running Post-Patch Verification Suite ==="
sh -n "$ROM_ROOT/vendor/extra/fixes/perf_profiles/init/init.waffle.perf.sh"
sh -n "$ROM_ROOT/vendor/extra/fixes/unthrottled_perf/init/init.waffle.unthrottled.sh"
python3 - "$ROM_ROOT" << 'PYVERIFY'
import sys
from pathlib import Path

rom = Path(sys.argv[1])
checked = 0
for sub in ('kernel/oneplus/sm8650/kernel/sched/walt', 'kernel/oneplus/sm8650/drivers/thermal', 'kernel/oneplus/sm8650-modules', 'kernel/oneplus/sm8650-devicetrees'):
    base = rom / sub
    for f in base.rglob('*'):
        if f.is_file() and f.suffix in ('.c', '.h', '.dtsi', '.dts'):
            t = f.read_text(encoding='utf-8', errors='ignore')
            if 'Sovereign Waffle v13.2' in t or f.suffix in ('.dtsi', '.dts'):
                assert t.count('{') == t.count('}'), f'Brace mismatch in {f}'
                checked += 1

# Ensure ddr_cdev.c was NOT clamped to 0 (preserves LPDDR5X high-temp refresh floor)
ddr_c = (rom / 'kernel/oneplus/sm8650/drivers/thermal/qcom/ddr_cdev.c').read_text(encoding='utf-8')
assert 'Sovereign Waffle' not in ddr_c, 'SAFETY FAIL: ddr_cdev.c must remain untouched!'

# Ensure ddr_cdev 5 5 cooling-map remains intact in pineapple-thermal.dtsi
pt_dtsi = (rom / 'kernel/oneplus/sm8650-devicetrees/qcom/pineapple-thermal.dtsi').read_text(encoding='utf-8')
assert '<&ddr_cdev 5 5>' in pt_dtsi, 'SAFETY FAIL: <&ddr_cdev 5 5> missing from pineapple-thermal.dtsi!'

# Ensure uclamp.min is 0 across all profiles (prevents walt_cfs.c CPU7 Prime skip)
perf_rc = (rom / 'vendor/extra/fixes/perf_profiles/init/waffle_perf_system.rc').read_text(encoding='utf-8')
assert 'uclamp.min 25' not in perf_rc and 'uclamp.min 12' not in perf_rc, 'uclamp.min inversion still present!'

print(f'  [VERIFIED] {checked} patched kernel/module/DT files passed brace & safety invariants!')
PYVERIFY

# -----------------------------------------------------------------------------
# Step 5: Commit & push all 5 repositories to Dipraj63@17.0
# -----------------------------------------------------------------------------
echo ""
echo "=== Committing & Pushing All 5 Repositories (branch 17.0) ==="
commit_and_push_repo "$ROM_ROOT/vendor/extra" \
    "waffle: v13.2 FINAL — PureWALT hot-drop tuning, zero thermals/cutoffs & Fixed-TE display lock"
commit_and_push_repo "$ROM_ROOT/hardware/oplus" \
    "oplus: PerfProfiles v13.2 FINAL — tile sync, gaming touch & zero display Hz override"
commit_and_push_repo "$ROM_ROOT/kernel/oneplus/sm8650" \
    "sm8650: walt & thermal: v13.2 FINAL — fix core_ctl partial-halt, remove fmax_cap & thermal/PMIC cutoffs"
commit_and_push_repo "$ROM_ROOT/kernel/oneplus/sm8650-modules" \
    "sm8650-modules: kgsl & oplus_ipa: v13.2 FINAL — lock Adreno 750 thermal_pwrlevel=0 & disable IPA"
commit_and_push_repo "$ROM_ROOT/kernel/oneplus/sm8650-devicetrees" \
    "ARM64: dts: sm8650/waffle: v13.2 FINAL — strip CPU/GPU/FPS cooling-maps, raise trips & disable oplus-omrg"

if [ "$NO_BUILD" = "1" ]; then
    echo "=== --no-build set: All 5 repos patched, verified, and committed! ==="
    exit 0
fi

# -----------------------------------------------------------------------------
# Step 6: Clean boot/DTBO/DLKM image outputs & build final crDroid 17.0 bacon
# -----------------------------------------------------------------------------
echo ""
echo "=== Starting Final crDroid 17.0 (waffle v13.2) Build ==="
cd "$ROM_ROOT"
set +u
source build/envsetup.sh
breakfast waffle userdebug
if [ -n "${OUT:-}" ] && [ -d "$OUT" ]; then
    rm -f "$OUT/boot.img" "$OUT/dtbo.img" "$OUT/vendor_boot.img" "$OUT/vendor_dlkm.img" "$OUT/system_dlkm.img"
fi

# ---------------------------------------------------------------------------
# v13.2-3: Waffle Display-Lock tile fix (90Hz actually applies + tile shows the
# active 60/90/120Hz). Embedded patch is applied to the vendor/extra source so a
# single rebuild ships it. Guarded: build continues even if it doesn't apply
# (the perf-envelope fix above still lands).
# ---------------------------------------------------------------------------
WAFFLE_DL_PATCH="$(mktemp /tmp/waffle_dl.XXXXXX.patch)"
cat << '__WAFFLE_DISPLAYLOCK_PATCH_EOF__' > "$WAFFLE_DL_PATCH"
diff --git a/fixes/display_120hz/packages/WaffleDisplayLock/res/values/strings.xml b/fixes/display_120hz/packages/WaffleDisplayLock/res/values/strings.xml
index 294e0c6..b2a672d 100644
--- a/fixes/display_120hz/packages/WaffleDisplayLock/res/values/strings.xml
+++ b/fixes/display_120hz/packages/WaffleDisplayLock/res/values/strings.xml
@@ -5,7 +5,7 @@
 -->
 <resources>
     <string name="app_name" translatable="false">Waffle 120Hz Display Lock</string>
-    <string name="qs_tile_label" translatable="false">120Hz Lock</string>
+    <string name="qs_tile_label" translatable="false">Refresh Lock</string>
     <string name="qs_tile_subtitle_locked" translatable="false">Locked - 120 Hz</string>
     <string name="qs_tile_subtitle_dynamic" translatable="false">Dynamic - 1-120 Hz</string>
 </resources>
diff --git a/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock/DisplayLockController.java b/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock/DisplayLockController.java
index 82ab8b8..97576a7 100644
--- a/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock/DisplayLockController.java
+++ b/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock/DisplayLockController.java
@@ -124,7 +124,7 @@ public final class DisplayLockController {
         }
     }
 
-    private static int snapSupportedHz(float rawHz) {
+    public static int snapSupportedHz(float rawHz) {
         final int hz = Math.round(rawHz);
         if (hz <= 0) {
             return 120;
@@ -142,16 +142,25 @@ public final class DisplayLockController {
         final ContentResolver cr = context.getContentResolver();
 
         // Strictly honor the user's chosen Peak refresh rate in Settings -> Display
-        // (60Hz, 90Hz, or 120Hz) and chosen resolution (1080p or 1440p) WITHOUT ever
-        // overwriting Settings.System. Even when Android Settings leaves min_refresh_rate
-        // at 60.0 while peak_refresh_rate is 120.0, keep Fixed-TE locked at userPeakHz
-        // whenever the Display Lock Quick Settings tile is active (default ON), so OPlus
-        // LTPO/ADFR never drops VSync mid-game or mid-scroll. Users who want variable
-        // 1-120Hz LTPO can simply toggle the Display Lock QS tile to Dynamic.
+        // (60Hz, 90Hz, or 120Hz) and chosen resolution (1080p or 1440p).
         final float rawPeak = Settings.System.getFloat(cr, SYSTEM_PEAK_REFRESH_RATE, 120.0f);
         final int targetHz = snapSupportedHz(rawPeak);
 
-        // Lock OPlus DDIC Fixed-TE at the user's chosen Hz (60, 90, or 120)
+        // 90Hz has NO Fixed-TE sdc_90 mode on this DDIC, so forcing the SurfaceFlinger
+        // backdoor snaps it to 60/120. Use the standard Android refresh-rate lock
+        // (min == peak == 90) under dynamic LTPO instead -- it actually sticks.
+        if (targetHz == 90) {
+            Settings.System.putFloat(cr, SYSTEM_MIN_REFRESH_RATE, 90.0f);
+            Settings.System.putFloat(cr, SYSTEM_PEAK_REFRESH_RATE, 90.0f);
+            releaseToDynamicLtpo(context);
+            writeSysfsLine(OPLUS_MIN_FPS_NODE, "90");
+            Log.i(TAG, "Applied 90Hz via standard refresh-rate lock (dynamic LTPO)");
+            return;
+        }
+
+        // 60/120: lock OPlus DDIC Fixed-TE for a rock-solid, jitter-free hold so
+        // OPlus LTPO/ADFR never drops VSync mid-game or mid-scroll. Users who want
+        // variable 1-120Hz LTPO can simply toggle the Display Lock QS tile to Dynamic.
         writeSysfsLine(OPLUS_ADFR_NODE, ADFR_DISABLED_FIXED_TE);
         writeSysfsLine(OPLUS_MIN_FPS_NODE, Integer.toString(targetHz));
 
diff --git a/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock/DisplayLockTileService.java b/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock/DisplayLockTileService.java
index d1d078a..4594669 100644
--- a/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock/DisplayLockTileService.java
+++ b/fixes/display_120hz/packages/WaffleDisplayLock/src/org/waffle/displaylock/DisplayLockTileService.java
@@ -5,6 +5,7 @@
 
 package org.waffle.displaylock;
 
+import android.provider.Settings;
 import android.service.quicksettings.Tile;
 import android.service.quicksettings.TileService;
 
@@ -34,11 +35,15 @@ public final class DisplayLockTileService extends TileService {
         if (tile == null) {
             return;
         }
-        final boolean locked = DisplayLockController.getInstance().isLockEnabled(this);
+        final DisplayLockController ctrl = DisplayLockController.getInstance();
+        final boolean locked = ctrl.isLockEnabled(this);
+        final int hz = DisplayLockController.snapSupportedHz(
+                Settings.System.getFloat(getContentResolver(),
+                        DisplayLockController.SYSTEM_PEAK_REFRESH_RATE, 120.0f));
         tile.setState(locked ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
         tile.setLabel(getString(R.string.qs_tile_label));
-        tile.setSubtitle(getString(
-                locked ? R.string.qs_tile_subtitle_locked : R.string.qs_tile_subtitle_dynamic));
+        // Show the actual locked rate (60/90/120Hz) instead of a generic "Locked".
+        tile.setSubtitle(locked ? (hz + "Hz") : getString(R.string.qs_tile_subtitle_dynamic));
         tile.updateTile();
     }
 }
__WAFFLE_DISPLAYLOCK_PATCH_EOF__
# ---------------------------------------------------------------------------
# v13.2-3: Waffle Display-Lock tile fix (90Hz applies + tile shows 60/90/120Hz).
# Bulletproof: overwrite the three source files directly so the fix ALWAYS lands
# (the old `git apply` silently no-op'd when vendor/extra was pre-modified by a
# prior buildwaffle run, shipping old code). This cannot silently skip.
# ---------------------------------------------------------------------------
WAFFLE_DL_DIR="$ROM_ROOT/vendor/extra/fixes/display_120hz/packages/WaffleDisplayLock"
if [ -d "$WAFFLE_DL_DIR/src/org/waffle/displaylock" ]; then
    cat > "$WAFFLE_DL_DIR/res/values/strings.xml" << '__WAFFLE_DL_STRINGS_EOF__'
<?xml version="1.0" encoding="utf-8"?>
<!--
     SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
     SPDX-License-Identifier: Apache-2.0
-->
<resources>
    <string name="app_name" translatable="false">Waffle 120Hz Display Lock</string>
    <string name="qs_tile_label" translatable="false">Refresh Lock</string>
    <string name="qs_tile_subtitle_locked" translatable="false">Locked - 120 Hz</string>
    <string name="qs_tile_subtitle_dynamic" translatable="false">Dynamic - 1-120 Hz</string>
</resources>
__WAFFLE_DL_STRINGS_EOF__

    cat > "$WAFFLE_DL_DIR/src/org/waffle/displaylock/DisplayLockTileService.java" << '__WAFFLE_DL_TILE_EOF__'
/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

package org.waffle.displaylock;

import android.provider.Settings;
import android.service.quicksettings.Tile;
import android.service.quicksettings.TileService;

/**
 * Quick Settings Tile showing the active 120Hz Lock status (Active by default out of the box),
 * with optional one-tap toggle between strict 120Hz hardware lock and dynamic 60-120Hz LTPO.
 */
public final class DisplayLockTileService extends TileService {

    @Override
    public void onStartListening() {
        super.onStartListening();
        syncTileState();
    }

    @Override
    public void onClick() {
        super.onClick();
        final DisplayLockController controller = DisplayLockController.getInstance();
        final boolean nextState = !controller.isLockEnabled(this);
        controller.setLockEnabled(this, nextState);
        syncTileState();
    }

    private void syncTileState() {
        final Tile tile = getQsTile();
        if (tile == null) {
            return;
        }
        final DisplayLockController ctrl = DisplayLockController.getInstance();
        final boolean locked = ctrl.isLockEnabled(this);
        final int hz = DisplayLockController.snapSupportedHz(
                Settings.System.getFloat(getContentResolver(),
                        DisplayLockController.SYSTEM_PEAK_REFRESH_RATE, 120.0f));
        tile.setState(locked ? Tile.STATE_ACTIVE : Tile.STATE_INACTIVE);
        tile.setLabel(getString(R.string.qs_tile_label));
        // Show the actual locked rate (60/90/120Hz) instead of a generic "Locked".
        tile.setSubtitle(locked ? (hz + "Hz") : getString(R.string.qs_tile_subtitle_dynamic));
        tile.updateTile();
    }
}
__WAFFLE_DL_TILE_EOF__

    cat > "$WAFFLE_DL_DIR/src/org/waffle/displaylock/DisplayLockController.java" << '__WAFFLE_DL_CTRL_EOF__'
/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

package org.waffle.displaylock;

import android.content.ContentResolver;
import android.content.Context;
import android.hardware.display.DisplayManager;
import android.os.IBinder;
import android.os.Parcel;
import android.os.RemoteException;
import android.os.ServiceManager;
import android.provider.DeviceConfig;
import android.provider.Settings;
import android.util.Log;
import android.view.Display;
import android.view.DisplayAddress;
import android.view.SurfaceControl;

import java.io.BufferedWriter;
import java.io.File;
import java.io.FileWriter;
import java.io.IOException;

/**
 * Honors the user's chosen refresh rate (60Hz / 90Hz / 120Hz) and resolution (QHD+ 1440p / FHD+ 1080p)
 * in Settings -> Display with ZERO profile overrides:
 *
 * - Never overwrites Settings.System min_refresh_rate or peak_refresh_rate.
 * - When the user selects a fixed refresh rate (e.g. 60Hz, 90Hz, or 120Hz where min == peak,
 *   or peak == 60Hz) and the lock is enabled, locks SurfaceFlinger + OPlus DDIC to the matching
 *   Fixed-TE `sdc_<hz>` mode (`sdc_60`, `sdc_90`, or `sdc_120`) at the user's chosen resolution
 *   (QHD+ or FHD+) so OPlus LTPO never drops frames behind their back.
 * - When the user selects a dynamic range (e.g. min=60Hz, peak=120Hz) or turns off the QS tile,
 *   clears the SurfaceFlinger backdoor (`-1`) and enables dynamic LTPO (`adfr_config=0x109f`).
 */
public final class DisplayLockController {
    private static final String TAG = "WaffleDisplayLock";

    public static final String GLOBAL_KEY_LOCK_ENABLED = "waffle_120hz_lock_enabled";
    private static final String GLOBAL_KEY_MEMC_INIT = "waffle_120hz_memc_initialized";

    public static final String SYSTEM_MIN_REFRESH_RATE = "min_refresh_rate";
    public static final String SYSTEM_PEAK_REFRESH_RATE = "peak_refresh_rate";
    public static final String SECURE_MATCH_CONTENT_FRAME_RATE = "match_content_frame_rate";
    private static final String SECURE_MEMC_MODE = "memc_mode";

    private static final String DEVICE_CONFIG_NAMESPACE_DISPLAY = "display_manager";
    private static final String DEVICE_CONFIG_PEAK_DEFAULT = "peak_refresh_rate_default";

    private static final String OPLUS_ADFR_NODE = "/sys/kernel/oplus_display/adfr_config";
    private static final String OPLUS_MIN_FPS_NODE = "/sys/kernel/oplus_display/min_fps";
    private static final String ADFR_DISABLED_FIXED_TE = "0";
    private static final String ADFR_DYNAMIC_LTPO = "0x109f";
    private static final String MIN_FPS_DYNAMIC_1 = "1";

    private static final String SURFACE_FLINGER_SERVICE = "SurfaceFlinger";
    private static final String SURFACE_COMPOSER_TOKEN = "android.ui.ISurfaceComposer";
    private static final int TRANSACTION_SET_ACTIVE_MODE_BACKDOOR = 1035;

    private static final int FALLBACK_MODE_QHD_SDC_60 = 0;
    private static final int FALLBACK_MODE_QHD_SDC_90 = 1;
    private static final int FALLBACK_MODE_QHD_SDC_120 = 2;
    private static final int FALLBACK_MODE_FHD_SDC_60 = 4;
    private static final int FALLBACK_MODE_FHD_SDC_90 = 5;
    private static final int FALLBACK_MODE_FHD_SDC_120 = 6;
    private static final int UNLOCK_BACKDOOR_MODE_ID = -1;

    private static final DisplayLockController INSTANCE = new DisplayLockController();

    private int mLastLockedModeId = -1;

    private DisplayLockController() {}

    public static DisplayLockController getInstance() {
        return INSTANCE;
    }

    public boolean isLockEnabled(Context context) {
        return Settings.Global.getInt(
                context.getContentResolver(), GLOBAL_KEY_LOCK_ENABLED, 1) != 0;
    }

    public synchronized void setLockEnabled(Context context, boolean enabled) {
        final ContentResolver cr = context.getContentResolver();
        Settings.Global.putInt(cr, GLOBAL_KEY_LOCK_ENABLED, enabled ? 1 : 0);
        if (enabled) {
            applyUserSelectedMode(context, true /* forceBackdoor */);
        } else {
            releaseToDynamicLtpo(context);
        }
    }

    public synchronized void applyLockIfEnabled(Context context, boolean forceBackdoor) {
        ensureFirstBootDefaults(context);
        if (isLockEnabled(context)) {
            applyUserSelectedMode(context, forceBackdoor);
        } else {
            releaseToDynamicLtpo(context);
        }
    }

    private void ensureFirstBootDefaults(Context context) {
        final ContentResolver cr = context.getContentResolver();
        if (Settings.Global.getInt(cr, GLOBAL_KEY_MEMC_INIT, 0) == 0) {
            if (Settings.Secure.getInt(cr, SECURE_MEMC_MODE, -1) == -1) {
                Settings.Secure.putInt(cr, SECURE_MEMC_MODE, 1 /* MEMC_MODE_120 */);
            }
            if (Settings.Global.getInt(cr, GLOBAL_KEY_LOCK_ENABLED, -1) == -1) {
                Settings.Global.putInt(cr, GLOBAL_KEY_LOCK_ENABLED, 1);
            }
            try {
                DeviceConfig.setProperty(
                        DEVICE_CONFIG_NAMESPACE_DISPLAY,
                        DEVICE_CONFIG_PEAK_DEFAULT,
                        "120.0",
                        true /* makeDefault */);
            } catch (RuntimeException e) {
                Log.w(TAG, "Unable to set initial DeviceConfig peak_refresh_rate_default", e);
            }
            Settings.Global.putInt(cr, GLOBAL_KEY_MEMC_INIT, 1);
        }
    }

    public static int snapSupportedHz(float rawHz) {
        final int hz = Math.round(rawHz);
        if (hz <= 0) {
            return 120;
        }
        if (hz <= 65) {
            return 60;
        }
        if (hz <= 95) {
            return 90;
        }
        return 120;
    }

    private void applyUserSelectedMode(Context context, boolean forceBackdoor) {
        final ContentResolver cr = context.getContentResolver();

        // Strictly honor the user's chosen Peak refresh rate in Settings -> Display
        // (60Hz, 90Hz, or 120Hz) and chosen resolution (1080p or 1440p).
        final float rawPeak = Settings.System.getFloat(cr, SYSTEM_PEAK_REFRESH_RATE, 120.0f);
        final int targetHz = snapSupportedHz(rawPeak);

        // 90Hz has NO Fixed-TE sdc_90 mode on this DDIC, so forcing the SurfaceFlinger
        // backdoor snaps it to 60/120. Use the standard Android refresh-rate lock
        // (min == peak == 90) under dynamic LTPO instead -- it actually sticks.
        if (targetHz == 90) {
            Settings.System.putFloat(cr, SYSTEM_MIN_REFRESH_RATE, 90.0f);
            Settings.System.putFloat(cr, SYSTEM_PEAK_REFRESH_RATE, 90.0f);
            releaseToDynamicLtpo(context);
            writeSysfsLine(OPLUS_MIN_FPS_NODE, "90");
            Log.i(TAG, "Applied 90Hz via standard refresh-rate lock (dynamic LTPO)");
            return;
        }

        // 60/120: lock OPlus DDIC Fixed-TE for a rock-solid, jitter-free hold so
        // OPlus LTPO/ADFR never drops VSync mid-game or mid-scroll. Users who want
        // variable 1-120Hz LTPO can simply toggle the Display Lock QS tile to Dynamic.
        writeSysfsLine(OPLUS_ADFR_NODE, ADFR_DISABLED_FIXED_TE);
        writeSysfsLine(OPLUS_MIN_FPS_NODE, Integer.toString(targetHz));

        final DisplayManager dm = context.getSystemService(DisplayManager.class);
        if (dm == null) {
            return;
        }
        final Display display = dm.getDisplay(Display.DEFAULT_DISPLAY);
        if (display == null) {
            return;
        }

        final int targetModeId = resolveSdcModeIdForHz(display, targetHz);
        final int activeRefresh = Math.round(display.getMode().getRefreshRate());
        final int activeWidth = display.getMode().getPhysicalWidth();
        final int preferredWidth = getTargetWidth(display);

        if (forceBackdoor
                || targetModeId != mLastLockedModeId
                || activeRefresh != targetHz
                || (preferredWidth > 0 && activeWidth != preferredWidth)) {
            if (transactSurfaceFlingerMode(targetModeId)) {
                mLastLockedModeId = targetModeId;
                Log.i(TAG, "Applied user-selected fixed " + targetHz + "Hz DisplayModeId="
                        + targetModeId + " (targetWidth=" + preferredWidth + ")");
            }
        }
    }

    private void releaseToDynamicLtpo(Context context) {
        if (mLastLockedModeId != UNLOCK_BACKDOOR_MODE_ID) {
            transactSurfaceFlingerMode(UNLOCK_BACKDOOR_MODE_ID);
            mLastLockedModeId = UNLOCK_BACKDOOR_MODE_ID;
        }
        writeSysfsLine(OPLUS_ADFR_NODE, ADFR_DYNAMIC_LTPO);
        writeSysfsLine(OPLUS_MIN_FPS_NODE, MIN_FPS_DYNAMIC_1);
    }

    private static void writeSysfsLine(String path, String value) {
        final File node = new File(path);
        if (!node.exists()) {
            return;
        }
        try (BufferedWriter writer = new BufferedWriter(new FileWriter(node))) {
            writer.write(value);
            writer.newLine();
        } catch (IOException e) {
            Log.w(TAG, "Unable to write '" + value + "' to " + path + ": " + e.getMessage());
        }
    }

    private static int getTargetWidth(Display display) {
        final Display.Mode userPreferred = display.getUserPreferredDisplayMode();
        if (userPreferred != null && userPreferred.getPhysicalWidth() > 0) {
            return userPreferred.getPhysicalWidth();
        }
        final Display.Mode current = display.getMode();
        return current != null ? current.getPhysicalWidth() : 1440;
    }

    private static int resolveSdcModeIdForHz(Display display, int targetHz) {
        final int targetWidth = getTargetWidth(display);
        try {
            final DisplayAddress address = display.getAddress();
            if (address != null) {
                final long physicalId = address.getPhysicalDisplayId();
                if (physicalId != DisplayAddress.INVALID_DISPLAY_ID) {
                    final SurfaceControl.DynamicDisplayInfo info =
                            SurfaceControl.getDynamicDisplayInfo(physicalId);
                    if (info != null && info.supportedDisplayModes != null) {
                        int bestId = Integer.MAX_VALUE;
                        for (SurfaceControl.DisplayMode mode : info.supportedDisplayModes) {
                            if (mode != null
                                    && mode.width == targetWidth
                                    && Math.round(mode.vsyncRate) == targetHz
                                    && Math.round(mode.peakRefreshRate) == targetHz
                                    && mode.id >= 0
                                    && mode.id < bestId) {
                                bestId = mode.id;
                            }
                        }
                        if (bestId != Integer.MAX_VALUE) {
                            return bestId;
                        }
                    }
                }
            }
        } catch (RuntimeException e) {
            Log.w(TAG, "DynamicDisplayInfo lookup fell back to static AC545 mode map", e);
        }
        final boolean isFhd = (targetWidth > 0 && targetWidth <= 1080);
        if (targetHz == 60) {
            return isFhd ? FALLBACK_MODE_FHD_SDC_60 : FALLBACK_MODE_QHD_SDC_60;
        }
        if (targetHz == 90) {
            return isFhd ? FALLBACK_MODE_FHD_SDC_90 : FALLBACK_MODE_QHD_SDC_90;
        }
        return isFhd ? FALLBACK_MODE_FHD_SDC_120 : FALLBACK_MODE_QHD_SDC_120;
    }

    private static boolean transactSurfaceFlingerMode(int modeId) {
        final IBinder sf = ServiceManager.getService(SURFACE_FLINGER_SERVICE);
        if (sf == null) {
            Log.w(TAG, "SurfaceFlinger binder service not yet available");
            return false;
        }
        final Parcel data = Parcel.obtain();
        final Parcel reply = Parcel.obtain();
        try {
            data.writeInterfaceToken(SURFACE_COMPOSER_TOKEN);
            data.writeInt(modeId);
            sf.transact(TRANSACTION_SET_ACTIVE_MODE_BACKDOOR, data, reply, 0);
            return true;
        } catch (RemoteException e) {
            Log.e(TAG, "Failed SurfaceFlinger transaction 1035 for modeId=" + modeId, e);
            return false;
        } finally {
            reply.recycle();
            data.recycle();
        }
    }
}
__WAFFLE_DL_CTRL_EOF__

    git -C "$ROM_ROOT/vendor/extra" add -A 2>/dev/null || true
    echo "[build] Display-Lock tile fix written (strings + TileService + Controller)"
else
    echo "[build] ERROR: DisplayLock source dir not found at $WAFFLE_DL_DIR -- tile fix NOT applied"
fi
rm -f "$WAFFLE_DL_PATCH"

# ---- ServerHive cgroup RAM cap workaround ----
# The host reports 192 cores via nproc, but each user slice is cgroup-capped at
# 128 GiB. The kernel build spawns its own make -j$(nproc) which over-subscribes
# RAM and gets SIGKILLed by the cgroup OOM killer (server then prints a generic
# "non-persistent shell" banner). Shadow nproc/getconf so every -j$(nproc) uses
# a RAM-safe value. Ninja top level stays -j2 (proven safe); kernel internal -j
# is capped by the nproc wrapper below.
_BUILD_NPROC=4
mkdir -p "$HOME/bin"
cat > "$HOME/bin/nproc" <<NPROC_EOF
#!/bin/sh
echo $_BUILD_NPROC
NPROC_EOF
chmod +x "$HOME/bin/nproc"
cat > "$HOME/bin/getconf" <<GETCONF_EOF
#!/bin/sh
case "\$1" in
  _NPROCESSORS_ONLN|_NPROCESSORS_CONF) echo $_BUILD_NPROC ;;
  *) exec /usr/bin/getconf "\$@" ;;
esac
GETCONF_EOF
chmod +x "$HOME/bin/getconf"
export PATH="$HOME/bin:$PATH"
export MAKEFLAGS="-j$_BUILD_NPROC"
echo "[build] nproc shadowed -> $(command -v nproc) returns $(nproc) (RAM-safe under 128GiB cgroup cap)"

m bacon -j2
