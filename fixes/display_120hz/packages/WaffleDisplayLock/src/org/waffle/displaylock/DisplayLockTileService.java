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
