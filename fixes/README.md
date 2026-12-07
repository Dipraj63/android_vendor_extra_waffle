# Modular Architecture of `vendor/extra/fixes/`

Each rule module under `fixes/<module_name>/` is self-contained and inherited from `vendor/extra/product.mk` inside `ifneq ($(filter %_waffle waffle,$(TARGET_PRODUCT)),)`:

| Module | Entry Makefile | Purpose |
| :--- | :--- | :--- |
| `fixes/display_120hz/` | `display_120hz.mk` | Permanent `SA-120Hz + Fixed-TE` lock across SurfaceFlinger, DisplayModeDirector, Settings, OplusLtpo (`overrides: ["OplusLtpo"]`), and BOE X1 kernel DDIC |
| `fixes/unthrottled_perf/` | `unthrottled_perf.mk` | Disables `thermal-engine-v2` & `horae`, replaces `android.hardware.thermal-service.qti` with unthrottled AIDL V3 HAL, unparks all 8 CPU cores, removes WALT `sched_fmax_cap`, and disables Adreno 750 KGSL throttling |

## Adding More Rules Later ("My ROM, My Rules")

1. Create `fixes/<your_rule>/<your_rule>.mk` (and optional `Android.bp` files in subdirectories -- Soong automatically discovers all `Android.bp` files inside the `vendor/extra` namespace).
2. Add `$(call inherit-product, vendor/extra/fixes/<your_rule>/<your_rule>.mk)` to `product.mk`.
3. Put any system property overrides in `PRODUCT_PRODUCT_PROPERTIES` (`/product/etc/build.prop` is loaded last by Android `init`, overriding `system`, `system_ext`, `vendor`, and `odm` without duplicate-key build conflicts).
4. Run `./vendor/extra/scripts/verify-rom-tree.sh` before `brunch waffle`.
