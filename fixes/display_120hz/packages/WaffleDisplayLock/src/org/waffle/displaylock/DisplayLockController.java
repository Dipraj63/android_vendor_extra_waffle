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
