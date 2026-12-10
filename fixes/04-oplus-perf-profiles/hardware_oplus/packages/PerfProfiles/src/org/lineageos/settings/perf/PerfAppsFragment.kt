/*
 * SPDX-FileCopyrightText: 2026 The LineageOS Project
 * SPDX-License-Identifier: Apache-2.0
 */

package org.lineageos.settings.perf

import android.content.Intent
import android.os.Bundle
import androidx.preference.ListPreference
import com.android.settingslib.widget.SettingsBasePreferenceFragment

class PerfAppsFragment : SettingsBasePreferenceFragment() {
    override fun onCreatePreferences(savedInstanceState: Bundle?, rootKey: String?) {
        val context = requireContext()
        val packageManager = context.packageManager
        val savedProfiles = PerfUtils.getAppProfiles(context)
        val screen = preferenceManager.createPreferenceScreen(context)
        preferenceScreen = screen

        val launcherIntent =
            Intent(Intent.ACTION_MAIN).apply { addCategory(Intent.CATEGORY_LAUNCHER) }

        val apps =
            packageManager
                .queryIntentActivities(launcherIntent, 0)
                .mapNotNull { it.activityInfo?.applicationInfo }
                .distinctBy { it.packageName }
                .filter { it.packageName != context.packageName }
                .map { it to it.loadLabel(packageManager).toString() }
                .sortedBy { (_, label) -> label.lowercase() }

        val entries = resources.getStringArray(R.array.perf_per_app_entries)
        val values = resources.getStringArray(R.array.perf_per_app_values)

        for ((appInfo, label) in apps) {
            val currentMode = savedProfiles[appInfo.packageName] ?: PerfUtils.MODE_DEFAULT
            screen.addPreference(
                ListPreference(context).apply {
                    key = appInfo.packageName
                    title = label
                    icon = appInfo.loadIcon(packageManager)
                    isPersistent = false
                    this.entries = entries
                    this.entryValues = values
                    value = currentMode.toString()
                    summary = getString(PerfUtils.modeLabelRes(currentMode))
                    setOnPreferenceChangeListener { pref, newValue ->
                        val nextMode = (newValue as String).toIntOrNull() ?: PerfUtils.MODE_DEFAULT
                        PerfUtils.setAppProfile(context, appInfo.packageName, nextMode)
                        pref.summary = getString(PerfUtils.modeLabelRes(nextMode))
                        true
                    }
                }
            )
        }
    }
}
