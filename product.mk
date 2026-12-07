#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Automatically inherited by LineageOS (`vendor/lineage/config/common.mk` line 2):
#   $(call inherit-product-if-exists, vendor/extra/product.mk)
#
# Guarded on TARGET_PRODUCT (not PRODUCT_DEVICE, because `common_full_phone.mk`
# is inherited before `PRODUCT_DEVICE := waffle` is assigned in `lineage_waffle.mk`).
# This keeps the repository 100% inert if the same Android tree builds other devices.
#

ifneq ($(filter %_waffle waffle,$(TARGET_PRODUCT)),)

PRODUCT_SOONG_NAMESPACES += \
    vendor/extra

# ---------------------------------------------------------------------------
# Custom Build-Time Fixes for OnePlus 12 (waffle)
# Add new modular fixes under `fixes/<fix_name>/<fix_name>.mk` and inherit below.
# ---------------------------------------------------------------------------

# Fix 01: Native Build-Time 120Hz Display Lock (eliminates 60Hz sticking out of the box)
$(call inherit-product, vendor/extra/fixes/display_120hz/display_120hz.mk)

endif
