/*
 * SPDX-FileCopyrightText: 2026 The LineageOS Project
 * SPDX-License-Identifier: Apache-2.0
 */

package org.lineageos.settings.perf

import android.app.ActivityTaskManager
import android.app.Service
import android.app.TaskStackListener
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.hardware.display.DisplayManager
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.Display

class PerfService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private val touchController = TouchController()

    private lateinit var displayManager: DisplayManager
    private lateinit var powerManager: PowerManager

    private var globalMode = PerfUtils.MODE_BALANCED
    private var autoGameEnabled = true
    private var appProfiles = emptyMap<String, Int>()
    private var gameSpaceModes = emptyMap<String, Int>()
    private var activeForegroundPkg: String? = null

    private val taskStackListener =
        object : TaskStackListener() {
            override fun onTaskStackChanged() {
                handler.post { updateForegroundPackage() }
            }
        }

    private val displayListener =
        object : DisplayManager.DisplayListener {
            override fun onDisplayAdded(displayId: Int) {}

            override fun onDisplayRemoved(displayId: Int) {}

            override fun onDisplayChanged(displayId: Int) {
                if (displayId == Display.DEFAULT_DISPLAY) {
                    evaluateAndApply()
                }
            }
        }

    private val settingsObserver =
        object : ContentObserver(handler) {
            override fun onChange(selfChange: Boolean) {
                reloadSettings()
                evaluateAndApply()
            }
        }

    private val stateReceiver =
        object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                evaluateAndApply()
            }
        }

    override fun onCreate() {
        super.onCreate()
        displayManager = getSystemService(DisplayManager::class.java)!!
        powerManager = getSystemService(PowerManager::class.java)!!

        reloadSettings()

        contentResolver.registerContentObserver(
            Settings.Secure.getUriFor(PerfUtils.KEY_GLOBAL_PROFILE),
            false,
            settingsObserver,
        )
        contentResolver.registerContentObserver(
            Settings.Secure.getUriFor(PerfUtils.KEY_AUTO_GAME),
            false,
            settingsObserver,
        )
        contentResolver.registerContentObserver(
            Settings.Secure.getUriFor(PerfUtils.KEY_APP_PROFILES),
            false,
            settingsObserver,
        )
        contentResolver.registerContentObserver(
            Settings.System.getUriFor(PerfUtils.KEY_GAMESPACE_LIST),
            false,
            settingsObserver,
        )

        runCatching {
            ActivityTaskManager.getService().registerTaskStackListener(taskStackListener)
        }.onFailure { Log.e(TAG, "Failed to register TaskStackListener", it) }

        displayManager.registerDisplayListener(
            displayListener,
            handler,
            DisplayManager.EVENT_TYPE_DISPLAY_STATE,
        )

        registerReceiver(
            stateReceiver,
            IntentFilter().apply {
                addAction(Intent.ACTION_USER_PRESENT)
                addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
            },
        )

        updateForegroundPackage()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        reloadSettings()
        evaluateAndApply()
        return START_STICKY
    }

    override fun onDestroy() {
        contentResolver.unregisterContentObserver(settingsObserver)
        runCatching {
            ActivityTaskManager.getService().unregisterTaskStackListener(taskStackListener)
        }
        displayManager.unregisterDisplayListener(displayListener)
        runCatching { unregisterReceiver(stateReceiver) }
        touchController.setGamingTouchEnabled(false)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun reloadSettings() {
        globalMode = PerfUtils.getGlobalProfile(this)
        autoGameEnabled = PerfUtils.isAutoGameEnabled(this)
        appProfiles = PerfUtils.getAppProfiles(this)
        gameSpaceModes = parseGameSpaceList()
    }

    private fun parseGameSpaceList(): Map<String, Int> {
        val raw =
            runCatching {
                Settings.System.getString(contentResolver, PerfUtils.KEY_GAMESPACE_LIST)
            }.getOrNull() ?: return emptyMap()

        val result = mutableMapOf<String, Int>()
        for (token in raw.split(";")) {
            if (token.isEmpty()) continue
            val parts = token.split("=")
            val pkg = parts.firstOrNull()?.trim().orEmpty()
            if (pkg.isEmpty()) continue
            val gsMode = parts.getOrNull(1)?.trim()?.toIntOrNull() ?: 2
            result[pkg] = gsMode
        }
        return result
    }

    private fun updateForegroundPackage() {
        val pkg =
            runCatching {
                ActivityTaskManager.getService().focusedRootTaskInfo?.topActivity?.packageName
            }.getOrNull()

        // Ignore transient SystemUI / permission dialogs so active games never bounce profiles
        if (pkg != null && pkg !in TRANSIENT_OVERLAY_PACKAGES) {
            activeForegroundPkg = pkg
        }
        evaluateAndApply()
    }

    private fun isKnownGame(pkg: String): Boolean {
        if (pkg in gameSpaceModes) return true
        if (KNOWN_GAME_PREFIXES.any { pkg.startsWith(it) }) return true
        return try {
            val info = packageManager.getApplicationInfo(pkg, 0)
            info.category == ApplicationInfo.CATEGORY_GAME ||
                (info.flags and ApplicationInfo.FLAG_IS_GAME) != 0
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }
    }

    private fun evaluateAndApply() {
        val display = displayManager.getDisplay(Display.DEFAULT_DISPLAY)
        val screenOn = display == null || display.state == Display.STATE_ON
        val batterySaver = powerManager.isPowerSaveMode

        val targetMode =
            if (!screenOn) {
                if (batterySaver || globalMode == PerfUtils.MODE_POWERSAVE) {
                    PerfUtils.MODE_POWERSAVE
                } else {
                    PerfUtils.MODE_BALANCED
                }
            } else {
                val pkg = activeForegroundPkg
                val explicitAppMode = pkg?.let { appProfiles[it] }
                when {
                    explicitAppMode != null -> explicitAppMode
                    autoGameEnabled &&
                        !batterySaver &&
                        globalMode != PerfUtils.MODE_POWERSAVE &&
                        pkg != null &&
                        isKnownGame(pkg) -> {
                        // Respect GameSpace Battery mode (3) if explicitly set there
                        when (gameSpaceModes[pkg]) {
                            3 -> PerfUtils.MODE_POWERSAVE
                            else -> PerfUtils.MODE_GAMING
                        }
                    }
                    batterySaver && globalMode == PerfUtils.MODE_BALANCED -> PerfUtils.MODE_POWERSAVE
                    else -> globalMode
                }
            }

        touchController.setGamingTouchEnabled(screenOn && targetMode == PerfUtils.MODE_GAMING)
        PerfUtils.applyEffectiveProfile(this, targetMode)
    }

    companion object {
        private const val TAG = "OplusPerfService"

        private val TRANSIENT_OVERLAY_PACKAGES =
            setOf(
                "com.android.systemui",
                "com.google.android.permissioncontroller",
                "com.android.permissioncontroller",
                "io.chaldeaprjkt.gamespace",
            )

        private val KNOWN_GAME_PREFIXES =
            listOf(
                "com.pubg.",
                "com.tencent.ig",
                "com.krafton.",
                "com.dts.freefire",
                "com.activision.callofduty",
                "com.garena.",
                "com.miHoYo.",
                "com.HoYoverse.",
                "com.riotgames.",
                "com.mobile.legends",
                "com.supercell.",
                "com.epicgames.",
                "com.ea.game",
                "com.gameloft.",
                "com.netmarble.",
                "com.netease.",
                "com.roblox.client",
                "com.mojang.minecraftpe",
            )
    }
}
