# Fix 04: Sovereign 4-Profile Performance & Gaming Engine (`OplusPerfProfiles`)

Native Android 16 QPR2 / crDroid `17.0` performance & gaming profile system for OnePlus 12 (`waffle` / `SM8650` WALT):

1. **Settings UI (`Settings -> Battery -> Performance profile`)**:
   - Material 3 Expressive `SelectorWithWidgetPreference` radio cards for **Power saving**, **Balanced**, **Performance**, and **Gaming**.
   - **Automatic game boost** toggle (detects `CATEGORY_GAME`, crDroid `GameSpace` user game list, and competitive mobile games such as BGMI).
   - **Per-app performance profiles** screen (`PerfAppsActivity`) to assign custom profiles to any installed app.
2. **Quick Settings Tile (`Performance`)**:
   - Single tap cycles `Balanced -> Performance -> Gaming -> Power saving`.
   - Long press opens **Performance profile** Settings.
3. **Power HAL Bridge (`hardware/oplus/power/power-mode.cpp`)**:
   - Implements `Mode::GAME`, `Mode::SUSTAINED_PERFORMANCE`, `Mode::FIXED_PERFORMANCE`, `Mode::GAME_LOADING`, and `Mode::LOW_POWER`.
4. **SM8650 WALT Hardware Controller (`/vendor/bin/init.waffle.perf.sh` + `waffle_perf_system.rc`)**:
   - Controls WALT `sched_fmax_cap`, `core_ctl` (`min_cpus`, `offline_delay_ms`, `sched_sbt_pause_cpus`), `sched_upmigrate`/`downmigrate`/`group_*`, `walt/down_rate_limit_us`, cgroup `uclamp`, Adreno 750 `kgsl-3d0` (`min_pwrlevel`, `max_pwrlevel`, `force_no_nap`, `idle_timer`), `bus_dcvs` (`LLCC`, `L3`, `DDR`, `UBWCP`), UFS 4.0 `clkscale_enable`, block `read_ahead_kb`, and OPlus `IOplusTouch` gaming touch polling.
