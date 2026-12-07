#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# Pre-build sanity verifier for `vendor/extra` inside an Android / LineageOS tree.
# Usage (from ROM source root):
#   ./vendor/extra/scripts/verify-rom-tree.sh
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXTRA_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
ROM_ROOT="$(cd "${EXTRA_ROOT}/../.." && pwd)"

echo "============================================================"
echo " Waffle Custom Fixes (vendor/extra) -- Build Tree Verifier"
echo "============================================================"
echo " Extra repo path : ${EXTRA_ROOT}"
echo " ROM tree root   : ${ROM_ROOT}"
echo ""

ERRORS=0

# 1. Verify placement at vendor/extra
if [[ "${EXTRA_ROOT}" != */vendor/extra ]]; then
    echo "[WARN] Repository is not currently placed at <rom-root>/vendor/extra"
    echo "       Expected path inside a ROM build tree: <rom-root>/vendor/extra"
else
    echo "[PASS] Repository is placed at vendor/extra"
fi

# 2. Check ROM vendor makefile hook (`inherit-product-if-exists, vendor/extra/product.mk`)
HOOK_FOUND=0
for mk in \
    "${ROM_ROOT}/vendor/lineage/config/common.mk" \
    "${ROM_ROOT}/vendor/aosp/config/common.mk" \
    "${ROM_ROOT}/vendor/custom/config/common.mk" \
    "${ROM_ROOT}/vendor/pixelos/config/common.mk" \
    "${ROM_ROOT}/vendor/yaap/config/common.mk"
do
    if [[ -f "${mk}" ]] && grep -q "vendor/extra/product.mk" "${mk}"; then
        echo "[PASS] Found automatic vendor/extra hook in ${mk#"${ROM_ROOT}/"}"
        HOOK_FOUND=1
    fi
done

if [[ "${HOOK_FOUND}" -eq 0 && -d "${ROM_ROOT}/vendor" ]]; then
    echo "[WARN] Could not find 'inherit-product-if-exists, vendor/extra/product.mk' in vendor/*/config/common.mk."
    echo "       If you are building a non-LineageOS ROM that lacks this hook, add this single line"
    echo "       at the top of your ROM vendor's config/common.mk:"
    echo "         \$(call inherit-product-if-exists, vendor/extra/product.mk)"
fi

# 3. Check sm8650-common/properties/product.prop for duplicate sysprop keys
PRODUCT_PROP="${ROM_ROOT}/device/oneplus/sm8650-common/properties/product.prop"
if [[ -f "${PRODUCT_PROP}" ]]; then
    CONFLICTS=0
    for key in \
        "debug.graphics.game_default_frame_rate.disabled" \
        "ro.surface_flinger.game_default_frame_rate_override" \
        "ro.surface_flinger.enable_frame_rate_override" \
        "ro.surface_flinger.use_content_detection_for_refresh_rate" \
        "ro.surface_flinger.set_idle_timer_ms" \
        "ro.surface_flinger.set_touch_timer_ms" \
        "debug.sf.frame_rate_category_mrr"
    do
        if grep -Eq "^[[:space:]]*${key}=" "${PRODUCT_PROP}"; then
            echo "[FAIL] Duplicate non-optional key '${key}' found in ${PRODUCT_PROP}"
            CONFLICTS=$((CONFLICTS + 1))
            ERRORS=$((ERRORS + 1))
        fi
    done
    if [[ "${CONFLICTS}" -eq 0 ]]; then
        echo "[PASS] Zero duplicate sysprop collisions with sm8650-common/properties/product.prop"
    fi
fi

# 4. Verify required files inside vendor/extra
REQUIRED_FILES=(
    "${EXTRA_ROOT}/Android.bp"
    "${EXTRA_ROOT}/product.mk"
    "${EXTRA_ROOT}/fixes/display_120hz/display_120hz.mk"
    "${EXTRA_ROOT}/fixes/display_120hz/overlay/WaffleFrameworks120HzOverlay/Android.bp"
    "${EXTRA_ROOT}/fixes/display_120hz/overlay/WaffleSettings120HzOverlay/Android.bp"
    "${EXTRA_ROOT}/fixes/display_120hz/overlay/WaffleSimpleSettings120HzOverlay/Android.bp"
    "${EXTRA_ROOT}/fixes/display_120hz/overlay/WaffleSimpleDeviceConfig120HzOverlay/Android.bp"
    "${EXTRA_ROOT}/fixes/display_120hz/packages/WaffleDisplayLock/Android.bp"
)

for req in "${REQUIRED_FILES[@]}"; do
    if [[ ! -f "${req}" ]]; then
        echo "[FAIL] Missing required file: ${req}"
        ERRORS=$((ERRORS + 1))
    fi
done

if [[ "${ERRORS}" -eq 0 ]]; then
    echo "[PASS] All required vendor/extra modules and manifests verified."
    echo ""
    echo "Ready to build! Run:"
    echo "  source build/envsetup.sh && lunch lineage_waffle-bp2a-userdebug && m bacon"
else
    echo ""
    echo "[ERROR] Verification failed with ${ERRORS} error(s)."
    exit 1
fi
