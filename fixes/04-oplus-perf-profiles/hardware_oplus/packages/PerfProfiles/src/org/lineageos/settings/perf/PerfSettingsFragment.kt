/*
 * SPDX-FileCopyrightText: 2026 The LineageOS Project
 * SPDX-License-Identifier: Apache-2.0
 */

package org.lineageos.settings.perf

import android.os.Bundle
import androidx.preference.Preference
import androidx.preference.SwitchPreferenceCompat
import com.android.settingslib.widget.SelectorWithWidgetPreference
import com.android.settingslib.widget.SettingsBasePreferenceFragment

class PerfSettingsFragment :
    SettingsBasePreferenceFragment(),
    SelectorWithWidgetPreference.OnClickListener,
    Preference.OnPreferenceChangeListener {

    private lateinit var radioMap: Map<Int, SelectorWithWidgetPreference>
    private lateinit var autoGameSwitch: SwitchPreferenceCompat

    override fun onCreatePreferences(savedInstanceState: Bundle?, rootKey: String?) {
        setPreferencesFromResource(R.xml.perf_settings, rootKey)

        radioMap =
            mapOf(
                PerfUtils.MODE_POWERSAVE to findPreference(KEY_POWERSAVE)!!,
                PerfUtils.MODE_BALANCED to findPreference(KEY_BALANCED)!!,
                PerfUtils.MODE_PERFORMANCE to findPreference(KEY_PERFORMANCE)!!,
                PerfUtils.MODE_GAMING to findPreference(KEY_GAMING)!!,
            )

        radioMap.values.forEach { pref -> pref.setOnClickListener(this) }

        autoGameSwitch = findPreference(KEY_AUTO_GAME)!!
        autoGameSwitch.onPreferenceChangeListener = this

        refreshUi()
    }

    override fun onResume() {
        super.onResume()
        refreshUi()
    }

    override fun onRadioButtonClicked(emiter: SelectorWithWidgetPreference) {
        val selectedMode =
            radioMap.entries.firstOrNull { it.value.key == emiter.key }?.key
                ?: PerfUtils.MODE_BALANCED
        PerfUtils.setGlobalProfile(requireContext(), selectedMode)
        PerfUtils.applyEffectiveProfile(requireContext(), selectedMode)
        updateRadioSelection(selectedMode)
    }

    override fun onPreferenceChange(preference: Preference, newValue: Any?): Boolean {
        if (preference.key == KEY_AUTO_GAME) {
            PerfUtils.setAutoGameEnabled(requireContext(), newValue as Boolean)
            return true
        }
        return false
    }

    private fun refreshUi() {
        val context = requireContext()
        updateRadioSelection(PerfUtils.getGlobalProfile(context))
        autoGameSwitch.isChecked = PerfUtils.isAutoGameEnabled(context)
    }

    private fun updateRadioSelection(selectedMode: Int) {
        radioMap.forEach { (mode, pref) -> pref.isChecked = (mode == selectedMode) }
    }

    companion object {
        private const val KEY_POWERSAVE = "profile_powersave"
        private const val KEY_BALANCED = "profile_balanced"
        private const val KEY_PERFORMANCE = "profile_performance"
        private const val KEY_GAMING = "profile_gaming"
        private const val KEY_AUTO_GAME = "perf_auto_game"
    }
}
