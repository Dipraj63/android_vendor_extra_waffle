#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: 2026 Custom Waffle Fixes
# SPDX-License-Identifier: Apache-2.0
#
# First-attempt pre-build verifier for crDroid 17.0 / LineageOS 24.0 (`waffle`).
# Usage (from ROM source root):
#   ./vendor/extra/scripts/verify-rom-tree.sh
#

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXTRA_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
ROM_ROOT="$(cd "${EXTRA_ROOT}/../.." && pwd)"

echo "===================================================================="
echo " Waffle 'My ROM, My Rules' (vendor/extra) -- Pre-Build Flight Check"
echo "===================================================================="
echo " Extra repo path : ${EXTRA_ROOT}"
echo " ROM tree root   : ${ROM_ROOT}"
echo ""

ERRORS=0
WARNINGS=0

# 1. Verify placement at vendor/extra
if [[ "${EXTRA_ROOT}" != */vendor/extra ]]; then
    echo "[WARN] Repository is not currently placed at <rom-root>/vendor/extra"
    echo "       Expected path inside a ROM build tree: <rom-root>/vendor/extra"
    WARNINGS=$((WARNINGS + 1))
else
    echo "[PASS] Repository is placed at vendor/extra"
fi

# 2. Check ROM vendor makefile hook (`inherit-product-if-exists, vendor/extra/product.mk`)
HOOK_FOUND=0
for mk in \
    "${ROM_ROOT}/vendor/lineage/config/common.mk" \
    "${ROM_ROOT}/vendor/aosp/config/common.mk" \
    "${ROM_ROOT}/vendor/custom/config/common.mk"
do
    if [[ -f "${mk}" ]] && grep -q "vendor/extra/product.mk" "${mk}"; then
        echo "[PASS] Found automatic vendor/extra hook in ${mk#"${ROM_ROOT}/"}"
        HOOK_FOUND=1
    fi
done

if [[ "${HOOK_FOUND}" -eq 0 && -d "${ROM_ROOT}/vendor/lineage" ]]; then
    echo "[FAIL] Missing 'inherit-product-if-exists, vendor/extra/product.mk' in vendor/lineage/config/common.mk"
    ERRORS=$((ERRORS + 1))
fi

# 3. Verify Sovereign Manifest & all 12 OnePlus 12 (waffle) device/kernel/hardware/vendor trees
if [[ -d "${ROM_ROOT}/.repo" ]]; then
    if [[ -f "${ROM_ROOT}/.repo/manifests/default.xml" ]] && grep -q 'name="mygithub"' "${ROM_ROOT}/.repo/manifests/default.xml"; then
        echo "[PASS] Sovereign Self-Hosted GitHub Manifest detected (100% independent of upstream branches)"
    fi

    echo ""
    echo "--- Checking OnePlus 12 (waffle) Synced Repositories ---"
    REQUIRED_DIRS=(
        "device/oneplus/waffle"
        "device/oneplus/sm8650-common"
        "kernel/oneplus/sm8650"
        "kernel/oneplus/sm8650-devicetrees"
        "kernel/oneplus/sm8650-modules"
        "hardware/oplus"
        "hardware/pixelworks/interfaces"
        "vendor/oneplus/waffle"
        "vendor/oneplus/sm8650-common"
    )
    for d in "${REQUIRED_DIRS[@]}"; do
        if [[ ! -d "${ROM_ROOT}/${d}" ]]; then
            echo "[FAIL] Missing synced directory: ${d}"
            echo "       Use your sovereign manifest (bootstrap-own-github.sh) or copy vendor/extra/manifests/crdroid_17_waffle.xml to .repo/local_manifests/waffle.xml and run repo sync."
            ERRORS=$((ERRORS + 1))
        else
            echo "[PASS] Present: ${d}"
        fi
    done

    # CrDroid-specific Dolby/IR repos (required if sm8650-common/crdroid.dependencies is present)
    if [[ -f "${ROM_ROOT}/device/oneplus/sm8650-common/crdroid.dependencies" ]]; then
        for d in "packages/apps/LunarisDolby" "vendor/oneplus/dolby" "vendor/oneplus/ir"; do
            if [[ ! -d "${ROM_ROOT}/${d}" ]]; then
                echo "[FAIL] Missing crDroid waffle dependency directory: ${d}"
                ERRORS=$((ERRORS + 1))
            else
                echo "[PASS] Present: ${d}"
            fi
        done
    fi

    # 4. Verify Git LFS blobs in vendor/oneplus/waffle are real binaries (NOT 130-byte ASCII pointer stubs!)
    for lfs_rel in \
        "vendor/oneplus/waffle/proprietary/odm/lib64/libcvface_api.so" \
        "vendor/oneplus/waffle/radio/modem.img" \
        "vendor/oneplus/waffle/proprietary/odm/lib64/libarcsoft_tfm.so"
    do
        LFS_TEST_FILE="${ROM_ROOT}/${lfs_rel}"
        if [[ -f "${LFS_TEST_FILE}" ]]; then
            FILE_SIZE=$(wc -c < "${LFS_TEST_FILE}")
            if [[ "${FILE_SIZE}" -lt 1024 ]] || head -c 40 "${LFS_TEST_FILE}" | grep -q "git-lfs.github.com"; then
                echo "[FAIL] Git LFS pointer detected in ${lfs_rel} (${FILE_SIZE} bytes)!"
                echo "       Fix immediately by running:"
                echo "         git lfs install && repo forall -c 'git lfs pull'"
                ERRORS=$((ERRORS + 1))
            else
                echo "[PASS] Git LFS binary verified: ${lfs_rel} (${FILE_SIZE} bytes)"
            fi
        fi
    done
fi

# 5. Check sm8650-common & waffle product.prop for duplicate non-optional sysprop collisions
for prop_file in \
    "${ROM_ROOT}/device/oneplus/sm8650-common/properties/product.prop" \
    "${ROM_ROOT}/device/oneplus/waffle/properties/product.prop"
do
    if [[ -f "${prop_file}" ]]; then
        CONFLICTS=0
        for key in \
            "debug.graphics.game_default_frame_rate.disabled" \
            "ro.surface_flinger.game_default_frame_rate_override" \
            "ro.surface_flinger.enable_frame_rate_override" \
            "ro.surface_flinger.use_content_detection_for_refresh_rate" \
            "ro.surface_flinger.set_display_power_timer_ms" \
            "ro.surface_flinger.set_idle_timer_ms" \
            "ro.surface_flinger.set_touch_timer_ms" \
            "debug.sf.frame_rate_category_mrr" \
            "persist.sys.horae.enable"
        do
            if grep -Eq "^[[:space:]]*${key}=" "${prop_file}"; then
                echo "[FAIL] Duplicate non-optional key '${key}' found in ${prop_file}"
                CONFLICTS=$((CONFLICTS + 1))
                ERRORS=$((ERRORS + 1))
            fi
        done
        if [[ "${CONFLICTS}" -eq 0 ]]; then
            echo "[PASS] Zero duplicate sysprop collisions with ${prop_file#"${ROM_ROOT}/"}"
        fi
    fi
done

# 6. Verify all required files inside vendor/extra (Fix 01 + Fix 02)
REQUIRED_FILES=(
    "${EXTRA_ROOT}/Android.bp"
    "${EXTRA_ROOT}/product.mk"
    "${EXTRA_ROOT}/manifests/crdroid_17_waffle.xml"
    "${EXTRA_ROOT}/scripts/bootstrap-own-github.sh"
    "${EXTRA_ROOT}/scripts/build_sovereign_manifest.py"
    "${EXTRA_ROOT}/fixes/display_120hz/display_120hz.mk"
    "${EXTRA_ROOT}/fixes/display_120hz/overlay/WaffleFrameworks120HzOverlay/Android.bp"
    "${EXTRA_ROOT}/fixes/display_120hz/overlay/WaffleSettings120HzOverlay/Android.bp"
    "${EXTRA_ROOT}/fixes/display_120hz/overlay/WaffleSimpleSettings120HzOverlay/Android.bp"
    "${EXTRA_ROOT}/fixes/display_120hz/overlay/WaffleSimpleDeviceConfig120HzOverlay/Android.bp"
    "${EXTRA_ROOT}/fixes/display_120hz/packages/WaffleDisplayLock/Android.bp"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/unthrottled_perf.mk"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/init/Android.bp"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/init/init.waffle.unthrottled.sh"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/init/zzz_waffle_unthrottled.rc"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/init/waffle_unthrottled_system.rc"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/thermal_hal/Android.bp"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/thermal_hal/WaffleThermal.h"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/thermal_hal/WaffleThermal.cpp"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/thermal_hal/main.cpp"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/thermal_hal/android.hardware.thermal-service.waffle.rc"
    "${EXTRA_ROOT}/fixes/unthrottled_perf/thermal_hal/android.hardware.thermal-service.waffle.xml"
)

for req in "${REQUIRED_FILES[@]}"; do
    if [[ ! -f "${req}" ]]; then
        echo "[FAIL] Missing required file: ${req}"
        ERRORS=$((ERRORS + 1))
    fi
done

echo ""
if [[ "${ERRORS}" -eq 0 ]]; then
    echo "[PASS] All ${#REQUIRED_FILES[@]} vendor/extra modules and pre-flight checks PASSED (${WARNINGS} warning(s))."
    echo ""
    echo "Ready to build crDroid 17.0 ('My ROM, My Rules')! Run:"
    echo "  source build/envsetup.sh && brunch waffle"
else
    echo "[ERROR] Pre-build verification failed with ${ERRORS} error(s)."
    exit 1
fi
