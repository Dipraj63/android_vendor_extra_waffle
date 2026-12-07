# `android_vendor_extra_waffle` -- "My ROM, My Rules" (crDroid 17.0 & LineageOS 24.0)

Standalone, zero-touch **`vendor/extra`** customization repository for the **OnePlus 12 (`waffle` / Snapdragon 8 Gen 3 `SM8650`)** targeting **crDroid 17.0** (and fully compatible with **LineageOS 24.0**).

Because `crdroidandroid/android_vendor_crdroid` (`vendor/lineage/config/common.mk` line 2) natively includes:

```makefile
$(call inherit-product-if-exists, vendor/extra/product.mk)
```

placing this repository at `<rom-root>/vendor/extra` bakes **every single optimization natively into the ROM images (`product.img`, `system_ext.img`, `vendor.img`) at compile time** with **zero edits to any upstream crDroid or LineageOS repository** (`repo sync` stays 100% clean forever).

---

## What Is Baked Into Your ROM

### Fix 01: Native Hardware-Level 120Hz Display Lock (`fixes/display_120hz/`)
- **SurfaceFlinger Property Overrides (`/product/etc/build.prop`)**: Disables MRR content-detection refresh switching, idle/touch/power downclock timers (`0 ms`), and 60fps game frame-rate overrides.
- **Priority-900 Static RRO Overlays (`system_ext`)**: Overrides `OPlusFrameworksResCommon` (300), `OPlusFrameworksResTarget` (350), `Settings`, `SimpleSettingsConfig`, and `SimpleDeviceConfig` so `DisplayModeDirector` boots locked at 120Hz (including HBM sunlight & HDR modes) with an empty app blacklist.
- **`WaffleDisplayLock` System Service + `OplusLtpo` Override**:
  - Cleanly replaces crDroid 17.0's `OplusLtpo` APK via Soong `overrides: ["OplusLtpo"]` so `OplusLtpo` cannot re-enable 1Hz LTPO (`adfr_config=0x109f`, `min_fps=1`) on `LOCKED_BOOT_COMPLETED`.
  - Locks `SurfaceFlinger` HWC mode via Binder transaction `1035` (`setActiveModeFromBackdoor`) to `sdc_120` (`SA-120Hz + Fixed-TE`, `hskew=0`: Mode `2` `1440x3168@120` or Mode `6` `1080x2376@120`), dynamically tracking live QHD+ <-> FHD+ resolution switches.
  - Locks kernel BOE X1 DDIC nodes `/sys/kernel/oplus_display/adfr_config` = `0x0` and `/sys/kernel/oplus_display/min_fps` = `120` (with an optional Quick Settings tile if you ever wish to toggle Dynamic LTPO).

### Fix 02: Zero-Throttling CPU / GPU / FPS / Thermal Engine (`fixes/unthrottled_perf/`)
- **Disables Qualcomm `thermal-engine-v2` (`/vendor/etc/init/zzz_waffle_unthrottled.rc`)**: Uses Android `init`'s lexicographical `.rc` sort order + `override` + `disabled` to prevent `/vendor/etc/thermal-engine.conf` from throttling CPU clusters at **35.0 C** shell temp (`3.30 GHz -> 2.13 GHz -> 0.96 GHz`) and Adreno 750 GPU clocks at **43.0 C** (`903 MHz -> 629 MHz -> 366 MHz`).
- **Disables OnePlus `horae` Daemon (`persist.sys.horae.enable=0` + `waffle_unthrottled_system.rc`)**: Overrides `sm8650-common`'s `system_ext.prop` default (`=1`) and stops `horae` even across dirty flashes.
- **Replaces `android.hardware.thermal-service.qti` with `android.hardware.thermal-service.waffle`**:
  - VINTF-compliant AIDL V3 `IThermal/default` HAL (`stem: "android.hardware.thermal-service.example"` matching AOSP's built-in `u:object_r:hal_thermal_default_exec:s0` SELinux rule).
  - Reads **real live Celsius hardware sensors** from `/sys/class/thermal/thermal_zone*` (`cpu-*`, `gpuss-*`, `skin-msm-therm`, `battery`, `nspss-*`) so CPU-Z, DevCheck, and GameSpace show genuine hardware temperatures.
  - Reports `ThrottlingSeverity::NONE (0)` across all normal & heavy gaming temperatures (`< 112 C` silicon die) and cool ADPF headroom (`< 0.45`), making it **architecturally impossible** for:
    1. `SkinThermalStatusObserver` in `DisplayModeDirector` to drop refresh rate to **60Hz** during heat-up;
    2. `ThermalManagerService` / `OplusMemc` / Chrome / SystemUI to enter thermal throttling states;
    3. Modern games (*Genshin Impact*, *Wuthering Waves*, *BGMI*, *CODM*, *Warzone*, Unity/Unreal ADPF) to self-cap FPS from 120/90/60 down to 45/30 FPS when the phone gets warm.
- **Unlocks All 8 CPU Cores, WALT Scheduler Ceilings & Adreno 750 GPU (`/vendor/bin/init.waffle.unthrottled.sh`)**:
  - Brings all 8 cores online and disables `core_ctl` core-parking across Silver (`2.27 GHz`), Gold (`3.15 GHz`), Titanium (`2.96 GHz`), and Prime Cortex-X4 (`3.30 GHz`).
  - Restores `/proc/sys/walt/sched_fmax_cap` (stock caps CPUs to `1.80 / 2.71 / 2.71 / 3.19 GHz`!) and `/proc/sys/walt/sched_max_freq_partial_halt` (`1.19 GHz`) to full hardware `cpuinfo_max_freq` (`2265600 / 3148800 / 2956800 / 3302400` kHz).
  - Sets Adreno 750 `/sys/class/kgsl/kgsl-3d0/throttling = 0`, `thermal_pwrlevel = 0`, `max_pwrlevel = 0` (`903 MHz` full GPU frequency unlocked).
- **Hardware Silicon Melt Protection Remains 100% Intact**: Kernel TSENS hardware trip points (`108-115 C` critical + `125 C` PMIC hardware reset in `qcom/pineapple-thermal.dtsi`) and `WaffleThermal`'s `112 C` `SHUTDOWN` safety trip remain untouched in silicon/kernel.

---

## Option A (Recommended): 100% Sovereign Self-Hosted GitHub Mode (Zero Reliance on Maintainers)

Want every OnePlus 12 (`waffle` / `sm8650`) repository, crDroid core repository, and the root `android` manifest hosted independently under **your own GitHub account** (NOT GitHub UI forks, with `crdroid.dependencies` stripped and every remaining repo cryptographically locked to exact 40-char commit SHAs so upstream changes can never affect your ROM)?

```bash
# 1. Authenticate GitHub CLI once:
sudo apt install -y gh git-lfs
gh auth login --hostname github.com --git-protocol https

# 2. Run the turnkey bootstrapper (add --all-crdroid to mirror all 64 crDroid repos too):
./scripts/bootstrap-own-github.sh --github-user YOUR_GITHUB_USERNAME

# 3. Initialize & build 100% from YOUR GitHub manifest forever:
mkdir -p ~/crdroid && cd ~/crdroid
repo init -u https://github.com/YOUR_GITHUB_USERNAME/android.git -b 17.0 --git-lfs --depth=1
repo sync -c --force-sync --optimized-fetch --no-tags --no-clone-bundle --prune -j8
repo forall -g lfs -c 'git lfs pull'
./vendor/extra/scripts/verify-rom-tree.sh
source build/envsetup.sh && brunch waffle
```

---

## Option B: Direct Local Mode (crDroid 17.0)

```bash
# 1. Inside your crDroid 17.0 workspace root:
mkdir -p .repo/local_manifests
cp vendor/extra/manifests/crdroid_17_waffle.xml .repo/local_manifests/waffle.xml

# 2. Sync all repos + pull Git LFS camera/radio binaries:
repo sync -c --no-clone-bundle --no-tags -j8
repo forall -c 'git lfs pull'

# 3. Run the pre-build flight check:
./vendor/extra/scripts/verify-rom-tree.sh

# 4. Build crDroid 17.0 for OnePlus 12:
source build/envsetup.sh
brunch waffle
```
