/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

package org.waffle.displaylock;

import android.app.Application;
import android.content.Intent;
import android.util.Log;

/**
 * Persistent system application (`android:persistent="true"`, `android.uid.system`).
 * Started automatically by ActivityManagerService during early system boot so the
 * 120Hz display lock engages immediately without waiting for user unlock.
 */
public final class DisplayLockApp extends Application {
    private static final String TAG = "WaffleDisplayLock";

    @Override
    public void onCreate() {
        super.onCreate();
        Log.i(TAG, "Initializing persistent Waffle 120Hz Display Lock");
        try {
            startService(new Intent(this, DisplayLockService.class));
        } catch (RuntimeException e) {
            Log.w(TAG, "Deferred DisplayLockService start to BootReceiver", e);
        }
    }
}
