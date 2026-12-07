# `android_vendor_extra_waffle` — Standalone Custom ROM Fixes for OnePlus 12 (`waffle`)

A standalone, zero-conflict **`vendor/extra`** repository for **OnePlus 12 (`waffle` / SM8650)** custom ROM builds (LineageOS 24.0 / Android 17 and AOSP-based ROMs).

All custom fixes live exclusively inside this repository (`vendor/extra`) — **zero files are modified** in `LineageOS/android_device_oneplus_waffle`, `LineageOS/android_device_oneplus_sm8650-common`, `LineageOS/android_kernel_oneplus_sm8650*`, or `LineageOS/android_frameworks_*`. Every `repo sync` stays 100% clean with zero merge conflicts, and every ROM build bakes your fixes directly into the system images out of the box (**no Magisk module or root required after flashing**).

---

## Included Fixes

### Fix 01 — Native Build-Time 120Hz Display Lock (`fixes/display_120hz/`)

Eliminates all four independent layers of the Android 15–17 / LineageOS 24.0 **60Hz sticking bug** on the OnePlus 12 BOE X1 (`AC545-P-3-A0005` LTPO) panel natively at build time:

| Layer | Upstream Root Cause | Build-Time Solution in `vendor/extra` |
| :--- | :--- | :--- |
| **1. `SurfaceFlinger` LTPO / MRR / Idle Timers** | `sm8650-common` sets `use_content_detection_for_refresh_rate=true` & `enable_frame_rate_override` defaults; `waffle` sets `set_idle_timer_ms=300` & `set_touch_timer_ms=350`; Android 16/17 `frame_rate_category_mrr` throttles `NORMAL` UI views (`ViewRootImpl`) to 60Hz. | **`PRODUCT_PRODUCT_PROPERTIES`** in `display_120hz.mk` writes overrides to `/product/etc/build.prop`. In Android `init` (`PropertyLoadBootDefaults()`), `/product/etc/build.prop` is loaded **last** (overriding `/system`, `/vendor`, and `/odm` — including `ro.surface_flinger.*`) while avoiding `post_process_props.py` duplicate-key build errors in `/vendor/build.prop`. |
| **2. `GameManagerService` 60Hz Throttle** | Android `GameManagerService` forces categorized games/apps down to a 60Hz frame-rate intervention unless disabled. | Sets `debug.graphics.game_default_frame_rate.disabled=true` and `ro.surface_flinger.game_default_frame_rate_override=120` in `/product/etc/build.prop` before `system_server` starts. |
| **3. `DisplayModeDirector` & Settings Defaults** | `OPlusFrameworksResCommon` (`priority="300"`) sets `config_defaultRefreshRate=0`, `OPlusSettingsResCommon` hides explicit Min/Max refresh rate controls, `DeviceConfig` sync can lower `peak_refresh_rate_default`, and `OplusMemc` defaults `memc_mode` to `0` (60fps). | Four static RROs on `system_ext` (`PARTITION_SYSTEM_EXT = 5`, **`android:priority="900"`**, outranking `waffle` `350` and `sm8650-common` `300`):<br>• `WaffleFrameworks120HzOverlay` (`config_defaultRefreshRate=120`, `config_defaultPeakRefreshRate=120`)<br>• `WaffleSettings120HzOverlay` (enables native Min & Max refresh rate dropdowns)<br>• `WaffleSimpleSettings120HzOverlay` (`min_refresh_rate=120.0`, `peak_refresh_rate=120.0`, `match_content_frame_rate=0`, `memc_mode=1`)<br>• `WaffleSimpleDeviceConfig120HzOverlay` (`display_manager/peak_refresh_rate_default=120.0`) |
| **4. Hardware `sdc_120` (`SA-120Hz + Fixed-TE`) Mode Lock** | Apps requesting explicit 60Hz `preferredDisplayModeId` (Priority 6/7 votes), Battery Saver, or `oplus_120` (`OA-120Hz + Single-TE`, `hskew=2`) selection can still pull the panel off true 120Hz Fixed-TE. | **`WaffleDisplayLock`** (`system_ext`, `certificate: "platform"`, `android.uid.system`, `directBootAware`, `persistent`): zero-polling event-driven system service that runs at boot as `AID_SYSTEM` (`uid=1000`), enforces `Settings` + `DeviceConfig`, and executes `SurfaceFlinger` Binder transaction `1035` (`mDebugDisplayModeSetByBackdoor = true`) on **`sdc_120` (`SA-120Hz + Fixed-TE`, `hskew=0`)**:<br>• **QHD+ (`1440×3168`)** → HWC `DisplayModeId` **`2`** (`wqhd_sdc_120`)<br>• **FHD+ (`1080×2376`)** → HWC `DisplayModeId` **`6`** (`fhd_sdc_120`)<br>Automatically follows live QHD+ ↔ FHD+ screen resolution changes in **Settings → Display → Screen resolution** (`DisplayListener`) and wakes from AOD/Doze cleanly. |

> **Built-in Quick Settings Tile (Optional Toggle):** Out of the box, the ROM boots **locked to 120Hz (`Locked · 120 Hz`)** with zero user action required. `WaffleDisplayLock` also ships a native **120Hz Lock** Quick Settings tile if you ever want to toggle temporarily between `Locked · 120 Hz` and `Dynamic · 60–120 Hz` without root.

---

## Repository Structure

```text
android_vendor_extra_waffle/
├── Android.bp                              # Isolated `soong_namespace {}` (inert for non-waffle targets)
├── product.mk                              # Auto-inherited by `vendor/lineage/config/common.mk` line 2
├── manifests/
│   └── waffle_extra.xml                    # Drop-in `.repo/local_manifests/waffle_extra.xml`
├── scripts/
│   └── verify-rom-tree.sh                  # Pre-build sanity & collision checker
└── fixes/
    ├── README.md                           # Guide & rules for adding future custom waffle fixes
    └── display_120hz/
        ├── display_120hz.mk                # Product properties + package declarations
        ├── overlay/
        │   ├── WaffleFrameworks120HzOverlay/
        │   ├── WaffleSettings120HzOverlay/
        │   ├── WaffleSimpleDeviceConfig120HzOverlay/
        │   └── WaffleSimpleSettings120HzOverlay/
        └── packages/
            └── WaffleDisplayLock/          # Persistent `android.uid.system` Java service + QS Tile
```

---

## Step 1 — Push This Repository to Your GitHub

1. Create a new **empty** repository on GitHub named **`android_vendor_extra_waffle`** (do *not* initialize with a README or license so pushing is conflict-free).
2. Push this initialized repository (either from your build server/Termux via Git, or by extracting the archive):

```bash
cd android_vendor_extra_waffle
git remote add origin https://github.com/<YOUR_GITHUB_USERNAME>/android_vendor_extra_waffle.git
git push -u origin lineage-24.0
```

*(If uploading directly from your phone browser on GitHub Mobile/Desktop view: create the empty repository on github.com → tap **uploading an existing file** or push from Termux `pkg install git` using a GitHub Personal Access Token.)*

---

## Step 2 — Include Automatically in Every ROM Build

LineageOS 24.0 (`vendor/lineage/config/common.mk`, line 2) automatically inherits `vendor/extra/product.mk`:

```makefile
$(call inherit-product-if-exists, vendor/extra/product.mk)
```

In your ROM build environment (`<rom-root>`), add the local manifest once:

```bash
mkdir -p .repo/local_manifests
cat > .repo/local_manifests/waffle_extra.xml << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<manifest>
  <project name="<YOUR_GITHUB_USERNAME>/android_vendor_extra_waffle"
           path="vendor/extra"
           remote="github"
           revision="lineage-24.0" />
</manifest>
EOF
```

Then sync and build normally:

```bash
repo sync -c --no-clone-bundle --no-tags -j$(nproc --all)

# Optional: run pre-build verification
./vendor/extra/scripts/verify-rom-tree.sh

# Build LineageOS 24.0 for OnePlus 12 (waffle)
source build/envsetup.sh
lunch lineage_waffle-bp2a-userdebug
m bacon
```

> **Building a non-LineageOS AOSP ROM?** If your ROM's `vendor/<rom>/config/common.mk` does not already include `vendor/extra/product.mk`, add `$(call inherit-product-if-exists, vendor/extra/product.mk)` at the top of `vendor/<rom>/config/common.mk`. Everything inside `WaffleDisplayLock`, `WaffleFrameworks120HzOverlay`, and `PRODUCT_PRODUCT_PROPERTIES` uses pure AOSP `platform_apis` with zero LineageOS SDK dependencies.

---

## Adding More Custom Fixes Later

See [`fixes/README.md`](fixes/README.md) for the modular template (`fixes/<fix_name>/<fix_name>.mk`) and OnePlus 12 build-system rules (`TARGET_PRODUCT` guarding, `PRODUCT_PRODUCT_PROPERTIES`, and `system_ext` `priority="900"` RROs).
