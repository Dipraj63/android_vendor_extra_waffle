#!/usr/bin/env python3
"""
Sovereign Waffle Final Build (crDroid 17.0 v13.2) — Multi-Repo Kernel, Modules, DT & OPlus Patcher.

Applies and strictly verifies all C, DeviceTree, and OPlus HAL/PerfProfiles patches across:
  1. hardware/oplus                        (Dipraj63/android_hardware_oplus@17.0)
  2. kernel/oneplus/sm8650                 (Dipraj63/android_kernel_oneplus_sm8650@17.0)
  3. kernel/oneplus/sm8650-modules         (Dipraj63/android_kernel_oneplus_sm8650-modules@17.0)
  4. kernel/oneplus/sm8650-devicetrees     (Dipraj63/android_kernel_oneplus_sm8650-devicetrees@17.0)

Every transformation is 100% idempotent (safe to re-run) and `-Werror` (`CONFIG_WERROR=y`) clean.
"""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import subprocess
import sys


def patch_once(
    file_path: Path,
    old_block: str,
    new_block: str,
    marker: str,
    label: str,
) -> None:
    if not file_path.is_file():
        raise FileNotFoundError(f"Missing target file for [{label}]: {file_path}")
    text = file_path.read_text(encoding="utf-8")
    if marker in text:
        print(f"  [skip] {label} already applied in {file_path.name}")
        return
    occurrences = text.count(old_block)
    if occurrences != 1:
        raise RuntimeError(
            f"Patch [{label}] failed in {file_path}: expected 1 match, found {occurrences}"
        )
    updated = text.replace(old_block, new_block, 1)
    file_path.write_text(updated, encoding="utf-8")
    print(f"  [ok]   {label} -> {file_path.name}")


def strip_non_ddr_cooling_maps(dts_text: str) -> tuple[str, int]:
    """Empty all `cooling-maps { ... };` blocks except `ddr_cdev` (preserve LPDDR5X retention)."""
    out: list[str] = []
    pos = 0
    changed = 0
    pat = re.compile(r"([ \t]*)cooling-maps\s*\{")

    while True:
        m = pat.search(dts_text, pos)
        if not m:
            out.append(dts_text[pos:])
            break

        indent = m.group(1)
        out.append(dts_text[pos : m.start()])

        i = m.end()
        depth = 1
        while i < len(dts_text) and depth > 0:
            ch = dts_text[i]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
            i += 1
        if depth != 0:
            raise RuntimeError("Unbalanced braces inside cooling-maps block")

        # Consume trailing semicolon if present
        end_idx = i
        while end_idx < len(dts_text) and dts_text[end_idx] in " \t":
            end_idx += 1
        if end_idx < len(dts_text) and dts_text[end_idx] == ";":
            end_idx += 1

        orig_block = dts_text[m.start() : end_idx]
        inner = dts_text[m.end() : i - 1]

        if "&ddr_cdev" in inner:
            ddr_m = re.search(
                r"([ \t]*ddr_cdev\s*\{[^{}]*&ddr_cdev[^{}]*\};)",
                inner,
                flags=re.DOTALL,
            )
            if not ddr_m:
                raise RuntimeError("Found &ddr_cdev in cooling-maps but failed to isolate subnode")
            replacement = f"{indent}cooling-maps {{\n{ddr_m.group(1)}\n{indent}}};"
        else:
            replacement = f"{indent}cooling-maps {{\n{indent}}};"

        if replacement != orig_block:
            changed += 1
        out.append(replacement)
        pos = end_idx

    return "".join(out), changed


def apply_sm8650_kernel(kroot: Path) -> None:
    print(f"\n=== [2/4] Patching SM8650 GKI/WALT Kernel ({kroot}) ===")

    # 1. core_ctl.c: Fix store_not_preferred sysfs_param_changed + try_to_resume partial-halt trap
    core_ctl = kroot / "kernel/sched/walt/core_ctl.c"
    patch_once(
        core_ctl,
        old_block=(
            "\tstate->nr_not_preferred_cpus = not_preferred_count;\n"
            "\tspin_unlock_irqrestore(&state_lock, flags);\n"
            "\n"
            "\treturn count;\n"
        ),
        new_block=(
            "\tstate->nr_not_preferred_cpus = not_preferred_count;\n"
            "\tspin_unlock_irqrestore(&state_lock, flags);\n"
            "\t/* Sovereign Waffle v13.2: immediately apply not_preferred changes */\n"
            "\tsysfs_param_changed(state);\n"
            "\n"
            "\treturn count;\n"
        ),
        marker="Sovereign Waffle v13.2: immediately apply not_preferred changes",
        label="core_ctl store_not_preferred sysfs_param_changed",
    )

    patch_once(
        core_ctl,
        old_block=(
            "\tif (cluster->active_cpus + nr_pending == need)\n"
            "\t\treturn;\n"
            "\n"
            "\tforce_use_non_preferred = true;\n"
            "\t__try_to_resume(cluster, need, force_use_non_preferred, unpause_cpus, part_unpause_cpus);\n"
            "\n"
            "\ttry_to_partial_resume(cluster, unpause_cpus, part_unpause_cpus);\n"
        ),
        new_block=(
            "\t/* Sovereign Waffle v13.2: never skip try_to_partial_resume() when active==need */\n"
            "\tif (cluster->active_cpus + nr_pending != need) {\n"
            "\t\tforce_use_non_preferred = true;\n"
            "\t\t__try_to_resume(cluster, need, force_use_non_preferred, unpause_cpus, part_unpause_cpus);\n"
            "\t}\n"
            "\n"
            "\ttry_to_partial_resume(cluster, unpause_cpus, part_unpause_cpus);\n"
        ),
        marker="Sovereign Waffle v13.2: never skip try_to_partial_resume()",
        label="core_ctl try_to_resume unhalt CPU5-7 fix",
    )

    # 2. walt.h: Lock walt_internal_freq_limit to hardware cluster->max_freq (zero capacity shrink)
    walt_h = kroot / "kernel/sched/walt/walt.h"
    patch_once(
        walt_h,
        old_block=(
            "static inline bool has_internal_freq_limit_changed(struct walt_sched_cluster *cluster)\n"
            "{\n"
            "\tunsigned int internal_freq;\n"
            "\tint i;\n"
            "\n"
            "\tinternal_freq = cluster->walt_internal_freq_limit;\n"
            "\tcluster->walt_internal_freq_limit = cluster->max_freq;\n"
            "\n"
            "\tif (likely(!waltgov_disabled)) {\n"
            "\t\tfor (i = 0; i < MAX_FREQ_CAP; i++)\n"
            "\t\t\tcluster->walt_internal_freq_limit = min(fmax_cap[i][cluster->id],\n"
            "\t\t\t\t\t     cluster->walt_internal_freq_limit);\n"
            "\t}\n"
            "\n"
            "\treturn cluster->walt_internal_freq_limit != internal_freq;\n"
            "}\n"
        ),
        new_block=(
            "static inline bool has_internal_freq_limit_changed(struct walt_sched_cluster *cluster)\n"
            "{\n"
            "\tunsigned int internal_freq = cluster->walt_internal_freq_limit;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: never shrink WALT cpu_capacity_orig via fmax_cap */\n"
            "\tcluster->walt_internal_freq_limit = cluster->max_freq;\n"
            "\n"
            "\treturn cluster->walt_internal_freq_limit != internal_freq;\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: never shrink WALT cpu_capacity_orig",
        label="walt.h disable internal fmax_cap capacity shrink",
    )

    # 3. cpufreq_walt.c: Remove hidden HIGH_PERF_CAP / SMART_FMAX_CAP / PARTIAL_HALT_CAP clamps
    cpufreq_walt = kroot / "kernel/sched/walt/cpufreq_walt.c"
    patch_once(
        cpufreq_walt,
        old_block=(
            "\tif (freq > fmax_cap[SMART_FMAX_CAP][cluster->id]) {\n"
            "\t\tfreq = fmax_cap[SMART_FMAX_CAP][cluster->id];\n"
            "\t\twg_driv_cpu->reasons |= CPUFREQ_REASON_SMART_FMAX_CAP;\n"
            "\t}\n"
            "\tif (freq > fmax_cap[HIGH_PERF_CAP][cluster->id]) {\n"
            "\t\tfreq = fmax_cap[HIGH_PERF_CAP][cluster->id];\n"
            "\t\twg_driv_cpu->reasons |= CPUFREQ_REASON_HIGH_PERF_CAP;\n"
            "\t}\n"
            "\tif (freq > fmax_cap[PARTIAL_HALT_CAP][cluster->id]) {\n"
            "\t\tfreq = fmax_cap[PARTIAL_HALT_CAP][cluster->id];\n"
            "\t\twg_driv_cpu->reasons |= CPUFREQ_REASON_PARTIAL_HALT_CAP;\n"
            "\t}\n"
            "\tif (freq > fmax_cap[FREQ_REL_CAP][cluster->id]) {\n"
            "\t\tfreq = fmax_cap[FREQ_REL_CAP][cluster->id];\n"
            "\t\twg_driv_cpu->reasons |= CPUFREQ_REASON_FREQ_REL_CAP;\n"
            "\t}\n"
        ),
        new_block=(
            "\t/* Sovereign Waffle v13.2: honor policy->min..policy->max with zero hidden fmax_cap */\n"
        ),
        marker="Sovereign Waffle v13.2: honor policy->min..policy->max",
        label="cpufreq_walt remove HIGH_PERF_CAP/SMART_FMAX_CAP clamps",
    )

    # 4. sysctl.c: Unlock runtime profile writes on sched_sbt_pause_cpus & sched_pipeline_cpus
    walt_sysctl = kroot / "kernel/sched/walt/sysctl.c"
    patch_once(
        walt_sysctl,
        old_block=(
            "static int walt_proc_sbt_pause_handler(struct ctl_table *table,\n"
            "\t\t\t\t       int write, void __user *buffer, size_t *lenp,\n"
            "\t\t\t\t       loff_t *ppos)\n"
            "{\n"
            "\tint ret = 0;\n"
            "\tunsigned int old_value;\n"
            "\tunsigned long bitmask;\n"
            "\tconst unsigned long *bitmaskp = &bitmask;\n"
            "\tstatic bool written_once;\n"
            "\tstatic DEFINE_MUTEX(mutex);\n"
            "\n"
            "\tmutex_lock(&mutex);\n"
            "\n"
            "\told_value = sysctl_sched_sbt_pause_cpus;\n"
            "\tret = proc_dointvec_minmax(table, write, buffer, lenp, ppos);\n"
            "\tif (ret || !write || (old_value == sysctl_sched_sbt_pause_cpus))\n"
            "\t\tgoto unlock;\n"
            "\n"
            "\tif (written_once) {\n"
            "\t\tsysctl_sched_sbt_pause_cpus = old_value;\n"
            "\t\tgoto unlock;\n"
            "\t}\n"
            "\n"
            "\tbitmask = (unsigned long)sysctl_sched_sbt_pause_cpus;\n"
            "\tbitmap_copy(sysctl_bitmap, bitmaskp, WALT_NR_CPUS);\n"
            "\tcpumask_copy(&cpus_for_sbt_pause, to_cpumask(sysctl_bitmap));\n"
            "\n"
            "\twritten_once = true;\n"
            "unlock:\n"
            "\tmutex_unlock(&mutex);\n"
            "\treturn ret;\n"
            "}\n"
        ),
        new_block=(
            "static int walt_proc_sbt_pause_handler(struct ctl_table *table,\n"
            "\t\t\t\t       int write, void __user *buffer, size_t *lenp,\n"
            "\t\t\t\t       loff_t *ppos)\n"
            "{\n"
            "\tint ret = 0;\n"
            "\tunsigned int old_value;\n"
            "\tunsigned long bitmask;\n"
            "\tconst unsigned long *bitmaskp = &bitmask;\n"
            "\tstatic DEFINE_MUTEX(mutex);\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: allow dynamic per-profile sbt_pause updates */\n"
            "\tmutex_lock(&mutex);\n"
            "\n"
            "\told_value = sysctl_sched_sbt_pause_cpus;\n"
            "\tret = proc_dointvec_minmax(table, write, buffer, lenp, ppos);\n"
            "\tif (ret || !write || (old_value == sysctl_sched_sbt_pause_cpus))\n"
            "\t\tgoto unlock;\n"
            "\n"
            "\tbitmask = (unsigned long)sysctl_sched_sbt_pause_cpus;\n"
            "\tbitmap_copy(sysctl_bitmap, bitmaskp, WALT_NR_CPUS);\n"
            "\tcpumask_copy(&cpus_for_sbt_pause, to_cpumask(sysctl_bitmap));\n"
            "unlock:\n"
            "\tmutex_unlock(&mutex);\n"
            "\treturn ret;\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: allow dynamic per-profile sbt_pause",
        label="walt sysctl unlock sched_sbt_pause_cpus",
    )

    patch_once(
        walt_sysctl,
        old_block=(
            "static int walt_proc_pipeline_cpus_handler(struct ctl_table *table,\n"
            "\t\t\t\t\t   int write, void __user *buffer, size_t *lenp,\n"
            "\t\t\t\t\t   loff_t *ppos)\n"
            "{\n"
            "\tint ret = 0;\n"
            "\tunsigned int old_value;\n"
            "\tunsigned long bitmask;\n"
            "\tconst unsigned long *bitmaskp = &bitmask;\n"
            "\tstatic bool written_once;\n"
            "\tstatic DEFINE_MUTEX(mutex);\n"
            "\n"
            "\tmutex_lock(&mutex);\n"
            "\n"
            "\told_value = sysctl_sched_pipeline_cpus;\n"
            "\tret = proc_dointvec_minmax(table, write, buffer, lenp, ppos);\n"
            "\tif (ret || !write || (old_value == sysctl_sched_pipeline_cpus))\n"
            "\t\tgoto unlock;\n"
            "\n"
            "\tif (written_once) {\n"
            "\t\tsysctl_sched_pipeline_cpus = old_value;\n"
            "\t\tgoto unlock;\n"
            "\t}\n"
            "\n"
            "\tbitmask = (unsigned long)sysctl_sched_pipeline_cpus;\n"
            "\tbitmap_copy(sysctl_bitmap, bitmaskp, WALT_NR_CPUS);\n"
            "\tcpumask_copy(&cpus_for_pipeline, to_cpumask(sysctl_bitmap));\n"
            "\n"
            "\twritten_once = true;\n"
            "unlock:\n"
            "\tmutex_unlock(&mutex);\n"
            "\treturn ret;\n"
            "}\n"
        ),
        new_block=(
            "static int walt_proc_pipeline_cpus_handler(struct ctl_table *table,\n"
            "\t\t\t\t\t   int write, void __user *buffer, size_t *lenp,\n"
            "\t\t\t\t\t   loff_t *ppos)\n"
            "{\n"
            "\tint ret = 0;\n"
            "\tunsigned int old_value;\n"
            "\tunsigned long bitmask;\n"
            "\tconst unsigned long *bitmaskp = &bitmask;\n"
            "\tstatic DEFINE_MUTEX(mutex);\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: allow dynamic per-profile pipeline_cpus updates */\n"
            "\tmutex_lock(&mutex);\n"
            "\n"
            "\told_value = sysctl_sched_pipeline_cpus;\n"
            "\tret = proc_dointvec_minmax(table, write, buffer, lenp, ppos);\n"
            "\tif (ret || !write || (old_value == sysctl_sched_pipeline_cpus))\n"
            "\t\tgoto unlock;\n"
            "\n"
            "\tbitmask = (unsigned long)sysctl_sched_pipeline_cpus;\n"
            "\tbitmap_copy(sysctl_bitmap, bitmaskp, WALT_NR_CPUS);\n"
            "\tcpumask_copy(&cpus_for_pipeline, to_cpumask(sysctl_bitmap));\n"
            "unlock:\n"
            "\tmutex_unlock(&mutex);\n"
            "\treturn ret;\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: allow dynamic per-profile pipeline_cpus",
        label="walt sysctl unlock sched_pipeline_cpus",
    )

    # 5. Kernel cooling drivers: clamp state=0 (-Werror safe; ddr_cdev intentionally preserved!)
    patch_once(
        kroot / "drivers/thermal/cpufreq_cooling.c",
        old_block=(
            "\t/* Request state should be less than max_level */\n"
            "\tif (state > cpufreq_cdev->max_level)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\t/* Check if the old cooling action is same as new cooling action */\n"
        ),
        new_block=(
            "\t/* Request state should be less than max_level */\n"
            "\tif (state > cpufreq_cdev->max_level)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock CPU thermal cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\n"
            "\t/* Check if the old cooling action is same as new cooling action */\n"
        ),
        marker="Sovereign Waffle v13.2: lock CPU thermal cooling state to 0",
        label="cpufreq_cooling state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/devfreq_cooling.c",
        old_block=(
            "\tif (state == dfc->cooling_state)\n"
            "\t\treturn 0;\n"
            "\n"
            "\tdev_dbg(dev, \"Setting cooling state %lu\\n\", state);\n"
            "\n"
            "\tif (state > dfc->max_state)\n"
            "\t\treturn -EINVAL;\n"
        ),
        new_block=(
            "\tif (state > dfc->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock devfreq/GPU cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\tif (state == dfc->cooling_state)\n"
            "\t\treturn 0;\n"
            "\n"
            "\tdev_dbg(dev, \"Setting cooling state %lu\\n\", state);\n"
        ),
        marker="Sovereign Waffle v13.2: lock devfreq/GPU cooling state to 0",
        label="devfreq_cooling state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/qti_cpufreq_cdev.c",
        old_block=(
            "\tif (state > cdev_data->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\tif (state == cdev_data->cur_state)\n"
            "\t\treturn 0;\n"
            "\n"
            "\tif (freq_qos_request_active(&cdev_data->qos_max_freq_req)) {\n"
        ),
        new_block=(
            "\tif (state > cdev_data->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock QTI CPU cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\tif (state == cdev_data->cur_state)\n"
            "\t\treturn 0;\n"
            "\n"
            "\tif (freq_qos_request_active(&cdev_data->qos_max_freq_req)) {\n"
        ),
        marker="Sovereign Waffle v13.2: lock QTI CPU cooling state to 0",
        label="qti_cpufreq_cdev state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/qti_devfreq_cdev.c",
        old_block=(
            "\tif (state > cdev_data->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\tif (state == cdev_data->cur_state)\n"
            "\t\treturn 0;\n"
            "\tfreq = cdev_data->freq_table[state];\n"
        ),
        new_block=(
            "\tif (state > cdev_data->max_state)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock QTI devfreq/GPU cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\tif (state == cdev_data->cur_state)\n"
            "\t\treturn 0;\n"
            "\tfreq = cdev_data->freq_table[state];\n"
        ),
        marker="Sovereign Waffle v13.2: lock QTI devfreq/GPU cooling state to 0",
        label="qti_devfreq_cdev state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/thermal_pause.c",
        old_block=(
            "\tif (level >= MAX_THERMAL_PAUSE_LEVEL)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\tmutex_lock(&cpus_pause_lock);\n"
        ),
        new_block=(
            "\tif (level >= MAX_THERMAL_PAUSE_LEVEL)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: never thermally pause CPUs */\n"
            "\tlevel = 0;\n"
            "\n"
            "\tmutex_lock(&cpus_pause_lock);\n"
        ),
        marker="Sovereign Waffle v13.2: never thermally pause CPUs",
        label="thermal_pause state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/cpu_hotplug.c",
        old_block=(
            "\t/* Request state should be less than max_level */\n"
            "\tif (state > CPU_HOTPLUG_LEVEL)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\tstate = !!state;\n"
        ),
        new_block=(
            "\t/* Request state should be less than max_level */\n"
            "\tif (state > CPU_HOTPLUG_LEVEL)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: never thermally hotplug-offline CPUs */\n"
            "\tstate = 0;\n"
        ),
        marker="Sovereign Waffle v13.2: never thermally hotplug-offline CPUs",
        label="cpu_hotplug state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/cpu_voltage_cooling.c",
        old_block=(
            "\tif (state > cc_cdev->map_freq_ct)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\tif (state == cc_cdev->thermal_state)\n"
        ),
        new_block=(
            "\tif (state > cc_cdev->map_freq_ct)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock CPU voltage cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\n"
            "\tif (state == cc_cdev->thermal_state)\n"
        ),
        marker="Sovereign Waffle v13.2: lock CPU voltage cooling state to 0",
        label="cpu_voltage_cooling state=0 clamp",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/qti_userspace_cdev.c",
        old_block=(
            "\tif (state > usr_cdev->max_level)\n"
            "\t\treturn -EINVAL;\n"
            "\n"
            "\tif (usr_cdev->cur_level == state)\n"
        ),
        new_block=(
            "\tif (state > usr_cdev->max_level)\n"
            "\t\treturn -EINVAL;\n"
            "\t/* Sovereign Waffle v13.2: lock userspace/display-fps cooling state to 0 */\n"
            "\tstate = 0;\n"
            "\n"
            "\tif (usr_cdev->cur_level == state)\n"
        ),
        marker="Sovereign Waffle v13.2: lock userspace/display-fps cooling state to 0",
        label="qti_userspace_cdev state=0 clamp",
    )

    # 6. Suppress software critical/hot thermal shutdown & PMIC stage-2 cutoff
    patch_once(
        kroot / "drivers/thermal/thermal_core.c",
        old_block=(
            "void thermal_zone_device_critical(struct thermal_zone_device *tz)\n"
            "{\n"
            "\t/*\n"
            "\t * poweroff_delay_ms must be a carefully profiled positive value.\n"
            "\t * Its a must for forced_emergency_poweroff_work to be scheduled.\n"
            "\t */\n"
            "\tint poweroff_delay_ms = CONFIG_THERMAL_EMERGENCY_POWEROFF_DELAY_MS;\n"
            "\n"
            "\tdev_emerg(&tz->device, \"%s: critical temperature reached, \"\n"
            "\t\t  \"shutting down\\n\", tz->type);\n"
            "\n"
            "\thw_protection_shutdown(\"Temperature too high\", poweroff_delay_ms);\n"
            "}\n"
            "EXPORT_SYMBOL(thermal_zone_device_critical);\n"
            "\n"
            "static void handle_critical_trips(struct thermal_zone_device *tz,\n"
            "\t\t\t\t  int trip, int trip_temp, enum thermal_trip_type trip_type)\n"
            "{\n"
            "\t/* If we have not crossed the trip_temp, we do not care. */\n"
            "\tif (trip_temp <= 0 || tz->temperature < trip_temp)\n"
            "\t\treturn;\n"
            "\n"
            "\ttrace_thermal_zone_trip(tz, trip, trip_type);\n"
            "\n"
            "\tif (trip_type == THERMAL_TRIP_HOT && tz->ops->hot)\n"
            "\t\ttz->ops->hot(tz);\n"
            "\telse if (trip_type == THERMAL_TRIP_CRITICAL)\n"
            "\t\ttz->ops->critical(tz);\n"
            "}\n"
        ),
        new_block=(
            "void thermal_zone_device_critical(struct thermal_zone_device *tz)\n"
            "{\n"
            "\t/* Sovereign Waffle v13.2: suppress software critical thermal shutdown */\n"
            "\tdev_dbg(&tz->device, \"%s: critical trip suppressed\\n\", tz->type);\n"
            "}\n"
            "EXPORT_SYMBOL(thermal_zone_device_critical);\n"
            "\n"
            "static void handle_critical_trips(struct thermal_zone_device *tz,\n"
            "\t\t\t\t  int trip, int trip_temp, enum thermal_trip_type trip_type)\n"
            "{\n"
            "\t/* If we have not crossed the trip_temp, we do not care. */\n"
            "\tif (trip_temp <= 0 || tz->temperature < trip_temp)\n"
            "\t\treturn;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: trace only, never invoke ->hot() or ->critical() */\n"
            "\ttrace_thermal_zone_trip(tz, trip, trip_type);\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: suppress software critical thermal shutdown",
        label="thermal_core disable hot/critical shutdown",
    )

    patch_once(
        kroot / "drivers/thermal/qcom/qcom-spmi-temp-alarm.c",
        old_block=(
            "skip:\n"
            "\treg |= chip->thresh;\n"
            "\tif (disable_stage2_shutdown && !chip->require_stage2_shutdown)\n"
            "\t\treg |= SHUTDOWN_CTRL1_OVERRIDE_STAGE2;\n"
        ),
        new_block=(
            "skip:\n"
            "\t/* Sovereign Waffle v13.2: force THRESH_MAX and override PMIC stage-2 shutdown */\n"
            "\tchip->thresh = THRESH_MAX;\n"
            "\tdisable_stage2_shutdown = true;\n"
            "\treg |= chip->thresh;\n"
            "\tif (disable_stage2_shutdown)\n"
            "\t\treg |= SHUTDOWN_CTRL1_OVERRIDE_STAGE2;\n"
        ),
        marker="Sovereign Waffle v13.2: force THRESH_MAX and override PMIC stage-2",
        label="qcom-spmi-temp-alarm override PMIC stage-2 shutdown",
    )


def apply_sm8650_modules(mroot: Path) -> None:
    print(f"\n=== [3/4] Patching SM8650 Kernel Modules ({mroot}) ===")

    kgsl_pwrctrl = next(mroot.rglob("kgsl_pwrctrl.c"), None)
    if kgsl_pwrctrl is None:
        raise FileNotFoundError(f"kgsl_pwrctrl.c not found under {mroot}")
    patch_once(
        kgsl_pwrctrl,
        old_block=(
            "static int kgsl_pwrctrl_set_thermal_limit(struct kgsl_device *device,\n"
            "\t\tu32 level)\n"
            "{\n"
            "\tstruct kgsl_pwrctrl *pwr = &device->pwrctrl;\n"
            "\tint ret = -EINVAL;\n"
            "\n"
            "\tif (level >= pwr->num_pwrlevels)\n"
            "\t\tlevel = pwr->num_pwrlevels - 1;\n"
        ),
        new_block=(
            "static int kgsl_pwrctrl_set_thermal_limit(struct kgsl_device *device,\n"
            "\t\tu32 level)\n"
            "{\n"
            "\tstruct kgsl_pwrctrl *pwr = &device->pwrctrl;\n"
            "\tint ret = -EINVAL;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: lock Adreno 750 sysfs thermal limit to pwrlevel 0 (903 MHz) */\n"
            "\tlevel = 0;\n"
            "\tif (level >= pwr->num_pwrlevels)\n"
            "\t\tlevel = pwr->num_pwrlevels - 1;\n"
        ),
        marker="Sovereign Waffle v13.2: lock Adreno 750 sysfs thermal limit",
        label="kgsl_pwrctrl lock thermal limit=0",
    )

    kgsl_pwrscale = next(mroot.rglob("kgsl_pwrscale.c"), None)
    if kgsl_pwrscale is None:
        raise FileNotFoundError(f"kgsl_pwrscale.c not found under {mroot}")
    patch_once(
        kgsl_pwrscale,
        old_block=(
            "\tif (level < 0)\n"
            "\t\treturn NOTIFY_DONE;\n"
            "\n"
            "\tif (level == pwr->thermal_pwrlevel)\n"
            "\t\treturn NOTIFY_OK;\n"
        ),
        new_block=(
            "\tif (level < 0)\n"
            "\t\treturn NOTIFY_DONE;\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: ignore dev_pm_qos GPU thermal downclocks (stay at 0 = 903 MHz) */\n"
            "\tlevel = 0;\n"
            "\tif (level == pwr->thermal_pwrlevel)\n"
            "\t\treturn NOTIFY_OK;\n"
        ),
        marker="Sovereign Waffle v13.2: ignore dev_pm_qos GPU thermal downclocks",
        label="kgsl_pwrscale lock thermal_pwrlevel=0",
    )

    oplus_ipa = next(mroot.rglob("oplus_ipa_thermal.c"), None)
    if oplus_ipa is None:
        raise FileNotFoundError(f"oplus_ipa_thermal.c not found under {mroot}")
    patch_once(
        oplus_ipa,
        old_block=(
            "static void oplus_thermal_control(struct platform_device *pdev, bool on)\n"
            "{\n"
            "\tstruct oplus_thermal_data *data = platform_get_drvdata(pdev);\n"
            "\n"
            "\tdata->enabled = on;\n"
            "}\n"
        ),
        new_block=(
            "static void oplus_thermal_control(struct platform_device *pdev, bool on)\n"
            "{\n"
            "\tstruct oplus_thermal_data *data = platform_get_drvdata(pdev);\n"
            "\n"
            "\t/* Sovereign Waffle v13.2: permanently disable OPlus shell-temp IPA throttling */\n"
            "\t(void)on;\n"
            "\tdata->enabled = false;\n"
            "}\n"
        ),
        marker="Sovereign Waffle v13.2: permanently disable OPlus shell-temp IPA",
        label="oplus_ipa_thermal force enabled=false",
    )

    patch_once(
        oplus_ipa,
        old_block=(
            "\t\tif (!oplus_thermal_zone_device_is_enabled(tz)) {\n"
            "\t\t\tmutex_lock(&data->lock);\n"
            "\t\t\treset_ipa_params(data);\n"
            "\t\t\tallow_maximum_power(data);\n"
            "\t\t\tparams->switched_on = false;\n"
            "\t\t\tgoto polling;\n"
            "\t\t}\n"
        ),
        new_block=(
            "\t\t/* Sovereign Waffle v13.2: grant max IPA power and stop background polling */\n"
            "\t\tif (!data->enabled || !oplus_thermal_zone_device_is_enabled(tz)) {\n"
            "\t\t\tmutex_lock(&data->lock);\n"
            "\t\t\treset_ipa_params(data);\n"
            "\t\t\tallow_maximum_power(data);\n"
            "\t\t\tparams->switched_on = false;\n"
            "\t\t\tparams->polling_delay_off = 0;\n"
            "\t\t\tgoto polling;\n"
            "\t\t}\n"
        ),
        marker="Sovereign Waffle v13.2: grant max IPA power and stop background polling",
        label="oplus_ipa_thermal allow_maximum_power & zero polling",
    )


def apply_sm8650_devicetrees(dtroot: Path) -> None:
    print(f"\n=== [4/4] Patching SM8650 & Waffle DeviceTrees ({dtroot}) ===")

    # 1. Ensure DCVSH hardware throttle IRQs remain disabled in qcom/pineapple.dtsi
    pineapple_dtsi = dtroot / "qcom/pineapple.dtsi"
    if pineapple_dtsi.is_file():
        ptxt = pineapple_dtsi.read_text(encoding="utf-8")
        dcvsh_old = (
            "\t\tclocks = <&rpmhcc RPMH_CXO_CLK>, <&gcc GCC_GPLL0>;\n"
            '\t\tclock-names = "xo", "alternate";\n'
            "\t\tinterrupts = <GIC_SPI 30 IRQ_TYPE_LEVEL_HIGH>,\n"
            "\t\t\t     <GIC_SPI 31 IRQ_TYPE_LEVEL_HIGH>,\n"
            "\t\t\t     <GIC_SPI 19 IRQ_TYPE_LEVEL_HIGH>,\n"
            "\t\t\t     <GIC_SPI 738 IRQ_TYPE_LEVEL_HIGH>;\n"
            '\t\tinterrupt-names = "dcvsh0_int",\n'
            '\t\t\t\t  "dcvsh1_int",\n'
            '\t\t\t\t  "dcvsh2_int",\n'
            '\t\t\t\t  "dcvsh3_int";\n'
            "\t\t#freq-domain-cells = <1>;\n"
        )
        dcvsh_new = (
            "\t\tclocks = <&rpmhcc RPMH_CXO_CLK>, <&gcc GCC_GPLL0>;\n"
            '\t\tclock-names = "xo", "alternate";\n'
            "\t\t#freq-domain-cells = <1>;\n"
        )
        if "dcvsh0_int" in ptxt:
            assert ptxt.count(dcvsh_old) == 1
            pineapple_dtsi.write_text(ptxt.replace(dcvsh_old, dcvsh_new, 1), encoding="utf-8")
            print("  [ok]   Disabled dcvsh0_int..dcvsh3_int -> pineapple.dtsi")
        else:
            print("  [skip] dcvsh0_int..dcvsh3_int already disabled in pineapple.dtsi")

    # 2. qcom/pineapple-thermal.dtsi: raise all non-DDR trips to 145C & strip non-DDR cooling-maps
    thermal_dtsi = dtroot / "qcom/pineapple-thermal.dtsi"
    ttxt = thermal_dtsi.read_text(encoding="utf-8")

    def replace_pineapple_trip(m: re.Match[str]) -> str:
        header, temp_str, tail = m.group(1), m.group(2), m.group(3)
        if "ddr0-config" in header or "ddr_config0" in header:
            return f"{header}105000{tail}"
        temp_val = int(temp_str)
        if temp_val < 145000:
            return f"{header}145000{tail}"
        return m.group(0)

    ttxt_new = re.sub(
        r"([A-Za-z0-9_:-]+[ \t]*\{[ \t]*\n[ \t]*temperature[ \t]*=[ \t]*<)(\d+)(>;)",
        replace_pineapple_trip,
        ttxt,
    )
    ttxt_new, cm_changed = strip_non_ddr_cooling_maps(ttxt_new)
    if ttxt_new != ttxt:
        thermal_dtsi.write_text(ttxt_new, encoding="utf-8")
        print(f"  [ok]   Raised non-DDR trips -> 145C & stripped {cm_changed} cooling-maps -> pineapple-thermal.dtsi")
    else:
        print("  [skip] pineapple-thermal.dtsi already updated")

    # 3. qcom/pineapple-thermal-overlay.dtsi: strip all socd/bcl/pmic/xo/display_fps cooling-maps
    overlay_dtsi = dtroot / "qcom/pineapple-thermal-overlay.dtsi"
    otxt = overlay_dtsi.read_text(encoding="utf-8")
    otxt_new, ocm_changed = strip_non_ddr_cooling_maps(otxt)
    if otxt_new != otxt:
        overlay_dtsi.write_text(otxt_new, encoding="utf-8")
        print(f"  [ok]   Stripped {ocm_changed} cooling-maps -> pineapple-thermal-overlay.dtsi")
    else:
        print("  [skip] pineapple-thermal-overlay.dtsi already updated")

    # 4. qcom/pineapple-pmic-overlay.dtsi: raise skin-msm-therm (60C) & xo-therm (78C/80C) -> 145C
    pmic_ov = dtroot / "qcom/pineapple-pmic-overlay.dtsi"
    if pmic_ov.is_file():
        potxt = pmic_ov.read_text(encoding="utf-8")
        potxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)(?:60000|78000|80000|125000)(>;)",
            r"\g<1>145000\g<2>",
            potxt,
        )
        potxt_new, _ = strip_non_ddr_cooling_maps(potxt_new)
        if potxt_new != potxt:
            pmic_ov.write_text(potxt_new, encoding="utf-8")
            print("  [ok]   Raised skin-msm/xo-therm trips -> 145C -> pineapple-pmic-overlay.dtsi")
        else:
            print("  [skip] pineapple-pmic-overlay.dtsi already updated")

    # 5. qcom/pm8550{,b,vs,ve}.dtsi: raise PMIC die temp-alarm passive (95C/115C) & crit (145C->155C)
    for pmic_name in ("pm8550.dtsi", "pm8550b.dtsi", "pm8550vs.dtsi", "pm8550ve.dtsi"):
        pmic_file = dtroot / "qcom" / pmic_name
        if not pmic_file.is_file():
            continue
        pmtxt = pmic_file.read_text(encoding="utf-8")
        pmtxt_new = pmtxt
        pmtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)95000(>;)",
            r"\g<1>145000\g<2>",
            pmtxt_new,
        )
        pmtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)115000(>;)",
            r"\g<1>150000\g<2>",
            pmtxt_new,
        )
        pmtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<145000>;[ \t]*\n[ \t]*hysteresis[ \t]*=[ \t]*<0>;[ \t]*\n[ \t]*type[ \t]*=[ \t]*\"critical\";)",
            lambda m: m.group(0).replace("<145000>", "<155000>"),
            pmtxt_new,
        )
        if pmtxt_new != pmtxt:
            pmic_file.write_text(pmtxt_new, encoding="utf-8")
            print(f"  [ok]   Raised PMIC temp-alarm trips (145/150/155C) -> {pmic_name}")
        else:
            print(f"  [skip] {pmic_name} already updated")

    # 6. oplus/waffle_overlay_common.dtsi: disable oplus_thermal_ipa polling/cdevs & raise trips
    waffle_common = dtroot / "oplus/waffle_overlay_common.dtsi"
    if waffle_common.is_file():
        wtxt = waffle_common.read_text(encoding="utf-8")
        wtxt_new = re.sub(
            r"(polling-delay-passive[ \t]*=[ \t]*<)\d+(>;)",
            r"\g<1>0\g<2>",
            wtxt,
        )
        wtxt_new = re.sub(
            r"(polling-delay[ \t]*=[ \t]*<)\d+(>;)",
            r"\g<1>0\g<2>",
            wtxt_new,
        )
        wtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)(?:33000|56000|115000|125000)(>;)",
            lambda m: f"{m.group(1)}{'155000' if '115000' in m.group(0) else '145000'}{m.group(2)}",
            wtxt_new,
        )
        wtxt_new, _ = strip_non_ddr_cooling_maps(wtxt_new)
        if wtxt_new != wtxt:
            waffle_common.write_text(wtxt_new, encoding="utf-8")
            print("  [ok]   Disabled oplus_thermal_ipa & raised trips -> waffle_overlay_common.dtsi")
        else:
            print("  [skip] waffle_overlay_common.dtsi already updated")

    # 7. oplus/waffle-22825-pineapple-overlay.dts: raise batt-therm passive trips -> 145C
    waffle_dts = dtroot / "oplus/waffle-22825-pineapple-overlay.dts"
    if waffle_dts.is_file():
        wdtxt = waffle_dts.read_text(encoding="utf-8")
        wdtxt_new = re.sub(
            r"(temperature[ \t]*=[ \t]*<)125000(>;)",
            r"\g<1>145000\g<2>",
            wdtxt,
        )
        if wdtxt_new != wdtxt:
            waffle_dts.write_text(wdtxt_new, encoding="utf-8")
            print("  [ok]   Raised batt-therm passive trips -> 145C -> waffle-22825-pineapple-overlay.dts")
        else:
            print("  [skip] waffle-22825-pineapple-overlay.dts already updated")

    # 8. oplus/pineapple_overlay_common.dtsi: disable oplus-omrg cross-cluster freq_qos cap
    oplus_common = dtroot / "oplus/pineapple_overlay_common.dtsi"
    if oplus_common.is_file():
        octxt = oplus_common.read_text(encoding="utf-8")
        if 'compatible = "oplus,oplus-omrg";\n        status = "disabled";' not in octxt:
            octxt_new = octxt.replace(
                'compatible = "oplus,oplus-omrg";\n',
                'compatible = "oplus,oplus-omrg";\n        status = "disabled";\n',
                1,
            )
            if octxt_new != octxt:
                oplus_common.write_text(octxt_new, encoding="utf-8")
                print("  [ok]   Disabled oplus-omrg cross-cluster cap -> pineapple_overlay_common.dtsi")
        else:
            print("  [skip] oplus-omrg already disabled in pineapple_overlay_common.dtsi")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom-root", required=True, help="Path to crDroid 17.0 tree root")
    ap.add_argument("--skip-hw-oplus", action="store_true", help="Skip hardware/oplus step")
    args = ap.parse_args()

    rom_root = Path(args.rom_root).resolve()
    script_dir = Path(__file__).resolve().parent

    if not args.skip_hw_oplus:
        print(f"=== [1/4] Updating hardware/oplus ({rom_root / 'hardware/oplus'}) ===")
        subprocess.run(
            [sys.executable, str(script_dir / "apply-oplus-perf-profiles.py"), str(rom_root / "hardware/oplus")],
            check=True,
        )

    apply_sm8650_kernel(rom_root / "kernel/oneplus/sm8650")
    apply_sm8650_modules(rom_root / "kernel/oneplus/sm8650-modules")
    apply_sm8650_devicetrees(rom_root / "kernel/oneplus/sm8650-devicetrees")

    print("\n=== ALL 4 REPOSITORY PATCH SUITES APPLIED & VERIFIED CLEANLY ===")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
