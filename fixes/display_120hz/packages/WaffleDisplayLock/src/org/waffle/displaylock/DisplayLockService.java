/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

package org.waffle.displaylock;

import android.app.Service;
import android.content.ContentResolver;
import android.content.Intent;
import android.database.ContentObserver;
import android.hardware.display.DisplayManager;
import android.net.Uri;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;
import android.view.Display;

/**
 * Zero-polling event-driven persistent service (`android.uid.system`).
 *
 * - Applies the 120Hz lock immediately upon startup.
 * - Observes `DisplayManager.DisplayListener` (`onDisplayChanged`) so live QHD+ <-> FHD+
 *   resolution changes in Settings (`Display.setUserPreferredDisplayMode`) and screen
 *   wake transitions (`STATE_OFF` / `STATE_DOZE` -> `STATE_ON`) immediately lock the
 *   matching `sdc_120` mode (`id=2` QHD+ or `id=6` FHD+) with zero polling wakeups.
 * - Observes `Settings` URIs so refresh-rate keys remain at 120.0 whenever the lock is active.
 */
public final class DisplayLockService extends Service {
    private static final String TAG = "WaffleDisplayLock";

    private final Handler mHandler = new Handler(Looper.getMainLooper());
    private DisplayManager mDisplayManager;
    private int mLastDisplayState = Display.STATE_UNKNOWN;

    private final DisplayManager.DisplayListener mDisplayListener =
            new DisplayManager.DisplayListener() {
                @Override
                public void onDisplayAdded(int displayId) {}

                @Override
                public void onDisplayRemoved(int displayId) {}

                @Override
                public void onDisplayChanged(int displayId) {
                    if (displayId != Display.DEFAULT_DISPLAY || mDisplayManager == null) {
                        return;
                    }
                    final Display display = mDisplayManager.getDisplay(Display.DEFAULT_DISPLAY);
                    if (display == null) {
                        return;
                    }
                    final int state = display.getState();
                    final boolean wokeToOn =
                            (mLastDisplayState != Display.STATE_ON && state == Display.STATE_ON);
                    mLastDisplayState = state;

                    if (state == Display.STATE_ON || state == Display.STATE_UNKNOWN) {
                        DisplayLockController.getInstance()
                                .applyLockIfEnabled(DisplayLockService.this, wokeToOn);
                    }
                }
            };

    private final ContentObserver mSettingsObserver =
            new ContentObserver(mHandler) {
                @Override
                public void onChange(boolean selfChange, Uri uri) {
                    DisplayLockController.getInstance()
                            .applyLockIfEnabled(DisplayLockService.this, false /* forceBackdoor */);
                }
            };

    @Override
    public void onCreate() {
        super.onCreate();
        Log.i(TAG, "Starting DisplayLockService");

        mDisplayManager = getSystemService(DisplayManager.class);
        if (mDisplayManager != null) {
            final Display display = mDisplayManager.getDisplay(Display.DEFAULT_DISPLAY);
            if (display != null) {
                mLastDisplayState = display.getState();
            }
            mDisplayManager.registerDisplayListener(mDisplayListener, mHandler);
        }

        final ContentResolver cr = getContentResolver();
        cr.registerContentObserver(
                Settings.System.getUriFor(DisplayLockController.SYSTEM_MIN_REFRESH_RATE),
                false,
                mSettingsObserver);
        cr.registerContentObserver(
                Settings.System.getUriFor(DisplayLockController.SYSTEM_PEAK_REFRESH_RATE),
                false,
                mSettingsObserver);
        cr.registerContentObserver(
                Settings.Secure.getUriFor(DisplayLockController.SECURE_MATCH_CONTENT_FRAME_RATE),
                false,
                mSettingsObserver);
        cr.registerContentObserver(
                Settings.Global.getUriFor(DisplayLockController.GLOBAL_KEY_LOCK_ENABLED),
                false,
                mSettingsObserver);

        DisplayLockController.getInstance().applyLockIfEnabled(this, true /* forceBackdoor */);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        DisplayLockController.getInstance().applyLockIfEnabled(this, true /* forceBackdoor */);
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (mDisplayManager != null) {
            mDisplayManager.unregisterDisplayListener(mDisplayListener);
        }
        getContentResolver().unregisterContentObserver(mSettingsObserver);
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
