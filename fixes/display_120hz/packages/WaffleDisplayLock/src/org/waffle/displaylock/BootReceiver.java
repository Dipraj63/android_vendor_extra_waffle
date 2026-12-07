/*
 * SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
 * SPDX-License-Identifier: Apache-2.0
 */

package org.waffle.displaylock;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.util.Log;

/**
 * Direct-Boot-aware receiver (`LOCKED_BOOT_COMPLETED` + `BOOT_COMPLETED`) ensuring
 * `DisplayLockService` is running and all refresh-rate settings are applied.
 */
public final class BootReceiver extends BroadcastReceiver {
    private static final String TAG = "WaffleDisplayLock";

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || intent.getAction() == null) {
            return;
        }
        Log.i(TAG, "Received boot broadcast: " + intent.getAction());
        context.startService(new Intent(context, DisplayLockService.class));
    }
}
