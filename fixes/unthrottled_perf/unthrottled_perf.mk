#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Fix 02: Zero-Throttling CPU / GPU / FPS / Thermal Engine ("My ROM, My Rules")
# for OnePlus 12 (waffle) on crDroid 17.0 & LineageOS 24.0.
#
# Eliminates every software thermal & scheduler throttle while keeping hardware
# silicon emergency shutdown (108-125C TSENS / PMIC reset) intact:
#   1. Disables OnePlus `/system_ext/bin/horae` userspace thermal daemon
#   2. Overrides & disables Qualcomm `/vendor/bin/thermal-engine-v2` (eliminates
#      35C shell-temp CPU frequency caps and 43C Adreno 750 GPU caps in
#      `/vendor/etc/thermal-engine.conf` plus internal SS-CLUSTER* rules)
#   3. Replaces `android.hardware.thermal-service.qti` with
#      `android.hardware.thermal-service.waffle` (live real Celsius readings,
#      ThrottlingSeverity::NONE below 112C silicon die, cool ADPF headroom so
#      DisplayModeDirector never locks 60Hz and games never self-drop FPS)
#   4. Unparks all 8 Snapdragon 8 Gen 3 cores (`core_ctl` disabled) and removes
#      Qualcomm WALT `sched_fmax_cap` / `sched_max_freq_partial_halt` & Adreno
#      750 KGSL thermal throttling at post-boot
#

# ---------------------------------------------------------------------------
# Disable OnePlus Horae thermal daemon (`/product/etc/build.prop` overrides
# `persist.sys.horae.enable=1` from `sm8650-common/properties/system_ext.prop`)
# ---------------------------------------------------------------------------
PRODUCT_PRODUCT_PROPERTIES += \
    persist.sys.horae.enable=0

# ---------------------------------------------------------------------------
# Unthrottled AIDL V3 Thermal HAL + Post-Boot CPU/GPU/Display Unlock Scripts
# ---------------------------------------------------------------------------
PRODUCT_PACKAGES += \
    android.hardware.thermal-service.waffle \
    init.waffle.unthrottled.sh \
    waffle_unthrottled_system.rc \
    zzz_waffle_unthrottled.rc
