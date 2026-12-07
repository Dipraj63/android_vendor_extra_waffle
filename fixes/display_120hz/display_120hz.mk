#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Fix 01: Native Build-Time 120Hz Display Lock for OnePlus 12 (waffle)
# Eliminates all 4 layers of the Android 15-17 / LineageOS 24.0 60Hz sticking
# bug natively at ROM build time -- zero Magisk module or post-flash steps needed.
#

# ---------------------------------------------------------------------------
# Layer 1 & Layer 2: Partition-Last System Property Overrides
# Written to `/product/etc/build.prop` (loaded LAST by `init` in
# `PropertyLoadBootDefaults()`, overriding `/system`, `/vendor`, and `/odm`
# with zero `post_process_props.py` duplicate-key conflict against `vendor.prop`).
# ---------------------------------------------------------------------------
PRODUCT_PRODUCT_PROPERTIES += \
    debug.graphics.game_default_frame_rate.disabled=true \
    ro.surface_flinger.game_default_frame_rate_override=120 \
    ro.surface_flinger.enable_frame_rate_override=false \
    ro.surface_flinger.use_content_detection_for_refresh_rate=false \
    ro.surface_flinger.set_idle_timer_ms=0 \
    ro.surface_flinger.set_touch_timer_ms=0 \
    debug.sf.frame_rate_category_mrr=0

# ---------------------------------------------------------------------------
# Layer 3 & Layer 4: Highest-Precedence Static RROs (`system_ext`, priority 900)
# + Native System-UID Display Lock Service (`WaffleDisplayLock`)
# ---------------------------------------------------------------------------
PRODUCT_PACKAGES += \
    WaffleDisplayLock \
    WaffleFrameworks120HzOverlay \
    WaffleSettings120HzOverlay \
    WaffleSimpleDeviceConfig120HzOverlay \
    WaffleSimpleSettings120HzOverlay
