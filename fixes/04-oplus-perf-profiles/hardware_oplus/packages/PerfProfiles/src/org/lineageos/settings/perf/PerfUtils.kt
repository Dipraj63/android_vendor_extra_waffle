/*
 * SPDX-FileCopyrightText: 2026 The LineageOS Project
 * SPDX-License-Identifier: Apache-2.0
 */

package org.lineageos.settings.perf

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.SystemProperties
import android.os.UserHandle
import android.provider.Settings
import android.service.quicksettings.TileService
import android.util.Log

object PerfUtils {
    private const val TAG = "OplusPerfProfiles"

    const val MODE_DEFAULT = -1
    const val MODE_POWERSAVE = 0
    const val MODE_BALANCED = 1
    const val MODE_PERFORMANCE = 2
    const val MODE_GAMING = 3

    const val KEY_GLOBAL_PROFILE = "oplus_perf_global_profile"
    const val KEY_AUTO_GAME = "oplus_perf_auto_game"
    const val KEY_APP_PROFILES = "oplus_perf_app_profiles"
    const val KEY_GAMESPACE_LIST = "gamespace_game_list"

    const val PROP_EFFECTIVE = "sys.oplus.perf.effective"

    fun clampMode(mode: Int): Int =
        when (mode) {
            MODE_POWERSAVE,
            MODE_BALANCED,
            MODE_PERFORMANCE,
            MODE_GAMING -> mode
            else -> MODE_BALANCED
        }

    fun getGlobalProfile(context: Context): Int =
        runCatching {
            clampMode(
                Settings.Secure.getInt(context.contentResolver, KEY_GLOBAL_PROFILE, MODE_BALANCED)
            )
        }.getOrDefault(MODE_BALANCED)

    fun setGlobalProfile(context: Context, mode: Int) {
        val valid = clampMode(mode)
        runCatching {
            Settings.Secure.putInt(context.contentResolver, KEY_GLOBAL_PROFILE, valid)
        }.onFailure { Log.e(TAG, "Failed to persist global profile", it) }
        ensureServiceRunning(context)
    }

    fun isAutoGameEnabled(context: Context): Boolean =
        runCatching {
            Settings.Secure.getInt(context.contentResolver, KEY_AUTO_GAME, 1) != 0
        }.getOrDefault(true)

    fun setAutoGameEnabled(context: Context, enabled: Boolean) {
        runCatching {
            Settings.Secure.putInt(context.contentResolver, KEY_AUTO_GAME, if (enabled) 1 else 0)
        }.onFailure { Log.e(TAG, "Failed to persist auto game toggle", it) }
        ensureServiceRunning(context)
    }

    fun getAppProfiles(context: Context): Map<String, Int> {
        val raw =
            runCatching {
                Settings.Secure.getString(context.contentResolver, KEY_APP_PROFILES)
            }.getOrNull() ?: return emptyMap()

        val result = mutableMapOf<String, Int>()
        for (entry in raw.split(",")) {
            val idx = entry.indexOf(':')
            if (idx <= 0 || idx >= entry.length - 1) continue
            val pkg = entry.substring(0, idx).trim()
            val mode = entry.substring(idx + 1).trim().toIntOrNull() ?: continue
            if (pkg.isNotEmpty() && mode in MODE_POWERSAVE..MODE_GAMING) {
                result[pkg] = mode
            }
        }
        return result
    }

    fun setAppProfile(context: Context, packageName: String, mode: Int) {
        val map = getAppProfiles(context).toMutableMap()
        if (mode in MODE_POWERSAVE..MODE_GAMING) {
            map[packageName] = mode
        } else {
            map.remove(packageName)
        }
        val serialized = map.entries.sortedBy { it.key }.joinToString(",") { "${it.key}:${it.value}" }
        runCatching {
            Settings.Secure.putString(context.contentResolver, KEY_APP_PROFILES, serialized)
        }.onFailure { Log.e(TAG, "Failed to persist per-app profiles", it) }
        ensureServiceRunning(context)
    }

    fun getEffectiveProfile(context: Context): Int =
        clampMode(SystemProperties.getInt(PROP_EFFECTIVE, getGlobalProfile(context)))

    fun applyEffectiveProfile(context: Context, mode: Int) {
        val valid = clampMode(mode)
        val current = SystemProperties.getInt(PROP_EFFECTIVE, -1)
        if (current != valid) {
            runCatching {
                SystemProperties.set(PROP_EFFECTIVE, valid.toString())
            }.onFailure { Log.e(TAG, "Failed to set $PROP_EFFECTIVE=$valid", it) }
        }
        refreshTile(context)
    }

    fun refreshTile(context: Context) {
        runCatching {
            TileService.requestListeningState(
                context,
                ComponentName(context, PerfTileService::class.java),
            )
        }
    }

    fun cycleNextMode(current: Int): Int =
        when (clampMode(current)) {
            MODE_BALANCED -> MODE_PERFORMANCE
            MODE_PERFORMANCE -> MODE_GAMING
            MODE_GAMING -> MODE_POWERSAVE
            MODE_POWERSAVE -> MODE_BALANCED
            else -> MODE_BALANCED
        }

    fun modeLabelRes(mode: Int): Int =
        when (mode) {
            MODE_POWERSAVE -> R.string.perf_mode_powersave
            MODE_BALANCED -> R.string.perf_mode_balanced
            MODE_PERFORMANCE -> R.string.perf_mode_performance
            MODE_GAMING -> R.string.perf_mode_gaming
            else -> R.string.perf_mode_default
        }

    fun modeIconRes(mode: Int): Int =
        when (clampMode(mode)) {
            MODE_POWERSAVE -> R.drawable.ic_perf_powersave
            MODE_BALANCED -> R.drawable.ic_perf_balanced
            MODE_PERFORMANCE -> R.drawable.ic_perf_performance
            MODE_GAMING -> R.drawable.ic_perf_gaming
            else -> R.drawable.ic_perf_balanced
        }

    fun ensureServiceRunning(context: Context) {
        runCatching {
            context.startServiceAsUser(Intent(context, PerfService::class.java), UserHandle.CURRENT)
        }.onFailure { Log.e(TAG, "Failed to start PerfService", it) }
    }
}
