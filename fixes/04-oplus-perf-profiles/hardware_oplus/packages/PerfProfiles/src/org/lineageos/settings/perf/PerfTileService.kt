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
