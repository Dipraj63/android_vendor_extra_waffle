# Adding Future Custom Fixes (`fixes/`)

Every custom OnePlus 12 (`waffle`) fix in this repository lives in its own isolated directory under `fixes/` so that:

1. **Upstream repositories remain 100% untouched** (`LineageOS/android_device_oneplus_waffle`, `LineageOS/android_device_oneplus_sm8650-common`, `LineageOS/android_kernel_oneplus_sm8650*`, `LineageOS/android_frameworks_*`).
2. **`repo sync` never produces merge conflicts.**
3. Individual fixes can be toggled on or off with a single `inherit-product` line in root `product.mk`.

---

## Standard Fix Module Layout

To add a new custom fix (for example, `fixes/my_new_fix/`):

```text
fixes/my_new_fix/
├── my_new_fix.mk          # Inherited from root `product.mk`
├── overlay/               # Optional static RROs (`system_ext_specific: true`, `priority="900"`)
├── packages/              # Optional system apps/services (`Android.bp`)
└── prebuilt/              # Optional prebuilt configs (`PRODUCT_COPY_FILES` or `prebuilt_etc`)
```

Then add one line inside the `ifneq ($(filter %_waffle waffle,$(TARGET_PRODUCT)),)` block in root `product.mk`:

```makefile
$(call inherit-product, vendor/extra/fixes/my_new_fix/my_new_fix.mk)
```

---

## Critical Build-System Rules for OnePlus 12 (`waffle`)

1. **Makefile Guarding:** Always guard in root `product.mk` with `ifneq ($(filter %_waffle waffle,$(TARGET_PRODUCT)),)` — **never** `ifeq ($(PRODUCT_DEVICE),waffle)`, because `vendor/lineage/config/common_full_phone.mk` inherits `vendor/extra/product.mk` *before* `PRODUCT_DEVICE := waffle` is assigned in `lineage_waffle.mk`.
2. **System Properties Without Duplicate-Key Build Errors:** Neither `sm8650-common` nor `waffle` sets `BUILD_BROKEN_DUP_SYSPROP := true`. Never re-declare keys already hardcoded with `=` in `sm8650-common/properties/vendor.prop` or `waffle/properties/vendor.prop` inside `PRODUCT_VENDOR_PROPERTIES`. Instead, place overrides in `PRODUCT_PRODUCT_PROPERTIES` (`/product/etc/build.prop`), which `init` (`PropertyLoadBootDefaults()` in `system/core/init/property_service.cpp`) loads **last** — overriding `/system`, `/system_ext`, `/vendor`, and `/odm` cleanly.
3. **BoardConfig Variables:** Do **not** set `BoardConfig` variables (such as `TARGET_VENDOR_PROP` or `TARGET_PRODUCT_PROP`) inside `product.mk` or `fixes/*/*.mk`; Kati enforces strict separation between product makefiles and `BoardConfig.mk`.
4. **RRO Overlay Priority:** `sm8650-common` uses `priority="300"` (`odm`), `waffle` uses `priority="350"` (`odm`), and `LineageFrameworksOverlay` uses `priority="300"` (`system_ext`). Declare custom RROs with `system_ext_specific: true` and `android:priority="900"` so they outrank every upstream overlay in both partition order and priority.
