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
 * Enforces all runtime layers of the OnePlus 12 (`waffle`) 120Hz lock natively as `AID_SYSTEM`:
 *
 * 1. Kernel OPlus DDIC LTPO override (`vendor_sysfs_graphics`):
 *    - `/sys/kernel/oplus_display/adfr_config = "0x0"` (disables OPLUS_ADFR LTPO state machine)
 *    - `/sys/kernel/oplus_display/min_fps = "120"` (locks panel floor to 120Hz)
 * 2. `DeviceConfig` (`display_manager/peak_refresh_rate_default = 120.0`, `makeDefault = true`)
 * 3. `Settings.System` (`min_refresh_rate = 120.0`, `peak_refresh_rate = 120.0`)
 * 4. `Settings.Secure` (`match_content_frame_rate = 0` = `SWITCHING_TYPE_NONE`, plus first-boot
 *    `memc_mode = 1` so Pixelworks Iris7 hardware MEMC defaults to 120fps instead of 60fps)
 * 5. `SurfaceFlinger` Binder transaction `1035` (`setActiveModeFromBackdoor`), locking
 *    `mDebugDisplayModeSetByBackdoor = true` on `sdc_120` (`SA-120Hz + Fixed-TE`, `hskew=0`):
 *    - HWC `DisplayModeId` `2` (`wqhd_sdc_120`, 1440x3168 @ 120Hz)
 *    - HWC `DisplayModeId` `6` (`fhd_sdc_120`, 1080x2376 @ 120Hz)
 *    while dynamically tracking live QHD+ <-> FHD+ resolution switches in Settings.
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
    private static final String ADFR_DISABLED_FIXED_TE = "0x0";
    private static final String ADFR_DYNAMIC_LTPO = "0x109f";
    private static final String MIN_FPS_LOCKED_120 = "120";
    private static final String MIN_FPS_DYNAMIC_1 = "1";

    private static final String SURFACE_FLINGER_SERVICE = "SurfaceFlinger";
    private static final String SURFACE_COMPOSER_TOKEN = "android.ui.ISurfaceComposer";
    private static final int TRANSACTION_SET_ACTIVE_MODE_BACKDOOR = 1035;

    private static final int FALLBACK_MODE_QHD_SDC_120 = 2;
    private static final int FALLBACK_MODE_FHD_SDC_120 = 6;
    private static final int UNLOCK_BACKDOOR_MODE_ID = -1;

    private static final float REFRESH_RATE_120 = 120.0f;
    private static final float REFRESH_RATE_60 = 60.0f;
    private static final float FLOAT_EPSILON = 0.1f;

    private static final DisplayLockController INSTANCE = new DisplayLockController();

    private int mLastLockedModeId = -1;

    private DisplayLockController() {}

    public static DisplayLockController getInstance() {
        return INSTANCE;
    }

    /**
     * Returns true when the 120Hz hardware lock is active.
     * Defaults to `1` (ENABLED out of the box on a freshly built ROM).
     */
    public boolean isLockEnabled(Context context) {
        return Settings.Global.getInt(
                context.getContentResolver(), GLOBAL_KEY_LOCK_ENABLED, 1) != 0;
    }

    /**
     * Enables or disables the 120Hz lock (used by the optional Quick Settings tile).
     */
    public synchronized void setLockEnabled(Context context, boolean enabled) {
        final ContentResolver cr = context.getContentResolver();
        Settings.Global.putInt(cr, GLOBAL_KEY_LOCK_ENABLED, enabled ? 1 : 0);
        if (enabled) {
            applyLock(context, true /* forceBackdoor */);
        } else {
            releaseLock(context);
        }
    }

    /**
     * Applies all kernel LTPO, Settings, DeviceConfig, and SurfaceFlinger `sdc_120` locks
     * when enabled (the default out-of-the-box state).
     */
    public synchronized void applyLockIfEnabled(Context context, boolean forceBackdoor) {
        ensureFirstBootDefaults(context);
        if (isLockEnabled(context)) {
            applyLock(context, forceBackdoor);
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
            Settings.Global.putInt(cr, GLOBAL_KEY_MEMC_INIT, 1);
        }
    }

    private void applyLock(Context context, boolean forceBackdoor) {
        final ContentResolver cr = context.getContentResolver();

        // 1. Kernel OPlus DDIC LTPO lock -> Fixed-TE SA-120Hz (`adfr_config=0x0`, `min_fps=120`)
        writeSysfsLine(OPLUS_ADFR_NODE, ADFR_DISABLED_FIXED_TE);
        writeSysfsLine(OPLUS_MIN_FPS_NODE, MIN_FPS_LOCKED_120);

        // 2. DeviceConfig default peak refresh rate = 120.0 (protects against GMS sync resets)
        try {
            final String currentProp = DeviceConfig.getProperty(
                    DEVICE_CONFIG_NAMESPACE_DISPLAY, DEVICE_CONFIG_PEAK_DEFAULT);
            if (!"120.0".equals(currentProp)) {
                DeviceConfig.setProperty(
                        DEVICE_CONFIG_NAMESPACE_DISPLAY,
                        DEVICE_CONFIG_PEAK_DEFAULT,
                        "120.0",
                        true /* makeDefault */);
            }
        } catch (RuntimeException e) {
            Log.w(TAG, "Unable to set DeviceConfig peak_refresh_rate_default", e);
        }

        // 3. Settings.System min_refresh_rate = 120.0 & peak_refresh_rate = 120.0
        final float minRate = Settings.System.getFloat(cr, SYSTEM_MIN_REFRESH_RATE, 0.0f);
        if (Math.abs(minRate - REFRESH_RATE_120) > FLOAT_EPSILON) {
            Settings.System.putFloat(cr, SYSTEM_MIN_REFRESH_RATE, REFRESH_RATE_120);
        }

        final float peakRate = Settings.System.getFloat(cr, SYSTEM_PEAK_REFRESH_RATE, 0.0f);
        if (Math.abs(peakRate - REFRESH_RATE_120) > FLOAT_EPSILON) {
            Settings.System.putFloat(cr, SYSTEM_PEAK_REFRESH_RATE, REFRESH_RATE_120);
        }

        // 4. Settings.Secure match_content_frame_rate = 0 (SWITCHING_TYPE_NONE)
        final int matchContent = Settings.Secure.getInt(cr, SECURE_MATCH_CONTENT_FRAME_RATE, -1);
        if (matchContent != 0) {
            Settings.Secure.putInt(cr, SECURE_MATCH_CONTENT_FRAME_RATE, 0);
        }

        // 5. SurfaceFlinger transaction 1035 -> lock `sdc_120` (SA-120Hz + Fixed-TE)
        final DisplayManager dm = context.getSystemService(DisplayManager.class);
        if (dm == null) {
            return;
        }
        final Display display = dm.getDisplay(Display.DEFAULT_DISPLAY);
        if (display == null) {
            return;
        }

        final int targetModeId = resolveSdc120ModeId(display);
        final int activeRefresh = Math.round(display.getMode().getRefreshRate());
        final int activeWidth = display.getMode().getPhysicalWidth();
        final int preferredWidth = getTargetWidth(display);

        if (forceBackdoor
                || targetModeId != mLastLockedModeId
                || activeRefresh != 120
                || (preferredWidth > 0 && activeWidth != preferredWidth)) {
            if (transactSurfaceFlingerMode(targetModeId)) {
                mLastLockedModeId = targetModeId;
                Log.i(TAG, "Locked SurfaceFlinger to sdc_120 DisplayModeId=" + targetModeId
                        + " (targetWidth=" + preferredWidth + ")");
            }
        }
    }

    private void releaseLock(Context context) {
        final ContentResolver cr = context.getContentResolver();
        // Passing modeId = -1 clears `mDebugDisplayModeSetByBackdoor` in SurfaceFlinger.cpp
        transactSurfaceFlingerMode(UNLOCK_BACKDOOR_MODE_ID);
        mLastLockedModeId = -1;

        writeSysfsLine(OPLUS_ADFR_NODE, ADFR_DYNAMIC_LTPO);
        writeSysfsLine(OPLUS_MIN_FPS_NODE, MIN_FPS_DYNAMIC_1);

        Settings.System.putFloat(cr, SYSTEM_MIN_REFRESH_RATE, REFRESH_RATE_60);
        Settings.System.putFloat(cr, SYSTEM_PEAK_REFRESH_RATE, REFRESH_RATE_120);
        Settings.Secure.putInt(cr, SECURE_MATCH_CONTENT_FRAME_RATE, 1);
        Log.i(TAG, "Released 120Hz lock (Dynamic LTPO 1-120Hz enabled)");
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

    /**
     * Resolves the 0-based SurfaceFlinger `DisplayModeId` for `sdc_120` (`SA-120Hz + Fixed-TE`)
     * matching the user's selected display width (1440 QHD+ or 1080 FHD+).
     *
     * On OnePlus 12 (`dsi-panel-AC545-P-3-A0005_dsc_cmd.dtsi`), `sdc_120` (`hskew=0`, Fixed-TE)
     * always precedes `oplus_120` (`hskew=2`, Single-TE) for each resolution:
     *   - QHD+ (1440x3168): id=2 (`wqhd_sdc_120`), id=3 (`wqhd_oplus_120`)
     *   - FHD+ (1080x2376): id=6 (`fhd_sdc_120`),  id=7 (`fhd_oplus_120`)
     * Selecting the lowest `mode.id` at `targetWidth` @ 120Hz deterministically picks `sdc_120`.
     */
    private static int resolveSdc120ModeId(Display display) {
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
                                    && Math.round(mode.vsyncRate) == 120
                                    && Math.round(mode.peakRefreshRate) == 120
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
        return (targetWidth > 0 && targetWidth <= 1080)
                ? FALLBACK_MODE_FHD_SDC_120
                : FALLBACK_MODE_QHD_SDC_120;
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
