#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Fix 01: Native Build-Time 120Hz Display Lock for OnePlus 12 (waffle)
# Eliminates all layers of 60Hz refresh-rate drops across crDroid 17.0 &
# LineageOS 24.0 natively at ROM build time -- zero Magisk module needed:
#   1. Overrides SurfaceFlinger idle/touch/power timers & MRR content detection
#   2. Overrides framework/Settings/SimpleDeviceConfig defaults via priority-900 RROs
#   3. Replaces crDroid OplusLtpo (which otherwise writes adfr_config=0x109f / min_fps=1
#      on LOCKED_BOOT_COMPLETED) with WaffleDisplayLock
#   4. Locks SurfaceFlinger HWC mode to sdc_120 (SA-120Hz + Fixed-TE) AND locks
#      kernel /sys/kernel/oplus_display/{adfr_config=0x0, min_fps=120}
#

# ---------------------------------------------------------------------------
# Partition-Last System Property Overrides (`/product/etc/build.prop`)
# Loaded LAST by `init` in `PropertyLoadBootDefaults()`, overriding `/system`,
# `/system_ext`, `/vendor`, and `/odm` with zero `post_process_props.py`
# duplicate-key conflict against `vendor.prop`.
# ---------------------------------------------------------------------------
PRODUCT_PRODUCT_PROPERTIES += \
    debug.graphics.game_default_frame_rate.disabled=true \
    ro.surface_flinger.game_default_frame_rate_override=120 \
    ro.surface_flinger.enable_frame_rate_override=false \
    ro.surface_flinger.use_content_detection_for_refresh_rate=false \
    ro.surface_flinger.set_display_power_timer_ms=0 \
    ro.surface_flinger.set_idle_timer_ms=0 \
    ro.surface_flinger.set_touch_timer_ms=0 \
    debug.sf.frame_rate_category_mrr=0

# ---------------------------------------------------------------------------
# Highest-Precedence Static RROs (`system_ext`, priority 900)
# + Native System-UID Display & Kernel LTPO Lock Service (`WaffleDisplayLock`,
#   which also declares `overrides: ["OplusLtpo"]` for crDroid 17.0)
# ---------------------------------------------------------------------------
PRODUCT_PACKAGES += \
    WaffleDisplayLock \
    WaffleFrameworks120HzOverlay \
    WaffleSettings120HzOverlay \
    WaffleSimpleDeviceConfig120HzOverlay \
    WaffleSimpleSettings120HzOverlay
