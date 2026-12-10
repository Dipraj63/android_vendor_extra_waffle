#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Automatically inherited by crDroid 17.0 & LineageOS 24.0
# (`vendor/lineage/config/common.mk` line 2):
#   $(call inherit-product-if-exists, vendor/extra/product.mk)
#
# Guarded on TARGET_PRODUCT (not PRODUCT_DEVICE, because `common_full_phone.mk`
# is inherited before `PRODUCT_DEVICE := waffle` is assigned in `lineage_waffle.mk`).
# Matches `lineage_waffle` (crDroid & LineageOS) as well as `aosp_waffle` / `waffle`.
#

ifneq ($(filter %_waffle waffle,$(TARGET_PRODUCT)),)

PRODUCT_SOONG_NAMESPACES += \
    vendor/extra

# ---------------------------------------------------------------------------
# "My ROM, My Rules" -- Custom Build-Time Modules for OnePlus 12 (waffle)
# ---------------------------------------------------------------------------

# Fix 01: Native Hardware-Level 120Hz Display Lock (SA-120Hz + Fixed-TE + OplusLtpo override)
ifneq ($(WAFFLE_DISABLE_120HZ_LOCK),true)
$(call inherit-product, vendor/extra/fixes/display_120hz/display_120hz.mk)
endif

# Fix 02: Zero-Throttling Thermal Engine (preserves 108-125C silicon safety)
ifneq ($(WAFFLE_DISABLE_UNTHROTTLED),true)
$(call inherit-product, vendor/extra/fixes/unthrottled_perf/unthrottled_perf.mk)
endif

# Fix 04: Sovereign 4-Profile Performance & Gaming Engine (Power Saving / Balanced / Performance / Gaming)
ifneq ($(WAFFLE_DISABLE_PERF_PROFILES),true)
$(call inherit-product, vendor/extra/fixes/perf_profiles/perf_profiles.mk)
endif

endif
