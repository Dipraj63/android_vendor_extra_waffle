/*
 * SPDX-FileCopyrightText: 2026 The LineageOS Project
 * SPDX-License-Identifier: Apache-2.0
 */

package org.lineageos.settings.perf

import android.os.RemoteException
import android.os.ServiceManager
import android.util.Log
import vendor.oplus.hardware.touch.IOplusTouch

class TouchController {
    private var gamingTouchActive = false
    private var savedGameSwitch: String? = null
    private var savedReportRate: String? = null

    private fun getTouchService(): IOplusTouch? {
        val binder = ServiceManager.checkService(SERVICE_NAME) ?: return null
        return IOplusTouch.Stub.asInterface(binder)
    }

    @Synchronized
    fun setGamingTouchEnabled(enabled: Boolean) {
        if (enabled == gamingTouchActive) return
        val touch = getTouchService() ?: return

        try {
            if (enabled) {
                savedGameSwitch =
                    runCatching { touch.touchReadNodeFile(DEFAULT_TP_IC_ID, NODE_GAME_SWITCH)?.trim() }
                        .getOrNull()
                savedReportRate =
                    runCatching { touch.touchReadNodeFile(DEFAULT_TP_IC_ID, NODE_REPORT_RATE)?.trim() }
                        .getOrNull()

                touch.touchWriteNodeFile(DEFAULT_TP_IC_ID, NODE_GAME_SWITCH, "1")
                if (touch.isTouchNodeSupport(DEFAULT_TP_IC_ID, NODE_REPORT_RATE) > 0) {
                    touch.touchWriteNodeFile(DEFAULT_TP_IC_ID, NODE_REPORT_RATE, "1")
                }
                gamingTouchActive = true
            } else {
                val restoreSwitch = if (savedGameSwitch == "1") "1" else "0"
                touch.touchWriteNodeFile(DEFAULT_TP_IC_ID, NODE_GAME_SWITCH, restoreSwitch)
                if (touch.isTouchNodeSupport(DEFAULT_TP_IC_ID, NODE_REPORT_RATE) > 0) {
                    val restoreRate = savedReportRate?.takeIf { it.isNotEmpty() } ?: "0"
                    touch.touchWriteNodeFile(DEFAULT_TP_IC_ID, NODE_REPORT_RATE, restoreRate)
                }
                gamingTouchActive = false
            }
        } catch (e: RemoteException) {
            Log.w(TAG, "Failed to update OPlus gaming touch state", e)
        }
    }

    companion object {
        private const val TAG = "OplusPerfTouch"
        private const val DEFAULT_TP_IC_ID = 0
        private const val NODE_GAME_SWITCH = 26
        private const val NODE_REPORT_RATE = 182
        private val SERVICE_NAME = "${IOplusTouch.DESCRIPTOR}/default"
    }
}
