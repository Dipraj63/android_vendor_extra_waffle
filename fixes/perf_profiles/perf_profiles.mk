#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Fix 04: Sovereign 4-Profile Performance & Gaming Engine
# (`Power Saving` / `Balanced` / `Performance` / `Gaming`)
#
# Provides:
#   1. Native Material 3 Expressive Settings screen (`Settings -> Battery -> Performance profile`)
#   2. Quick Settings Tile (`Performance` -- tap to cycle profiles, long-press for settings)
#   3. Automatic Game Boost + Per-App Performance Profiles + crDroid GameSpace Mode::GAME bridge
#   4. Real-time SM8650 WALT / core_ctl / Adreno 750 / bus_dcvs (LLCC/L3/DDR) / UFS 4.0 / OPlus Touch controller
#

PRODUCT_PRODUCT_PROPERTIES += \
    sys.oplus.perf.effective=1

PRODUCT_PACKAGES += \
    OplusPerfProfiles \
    init.waffle.perf.sh \
    waffle_perf_system.rc \
    zzz_waffle_zz_perf.rc
