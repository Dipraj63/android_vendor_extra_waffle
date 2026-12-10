#!/usr/bin/env python3
import argparse
import os
import sys
CASS_C = """\
// SPDX-License-Identifier: GPL-2.0
/*
 * Copyright (C) 2023-2025 Sultan Alsawaf <sultan@kerneltoast.com>.
 */

/**
 * DOC: Capacity Aware Superset Scheduler (CASS) description
 *
 * The Capacity Aware Superset Scheduler (CASS) optimizes runqueue selection of
 * CFS tasks. By using CPU capacity as a basis for comparing the relative
 * utilization between different CPUs, CASS fairly balances load across CPUs of
 * varying capacities. This results in improved multi-core performance,
 * especially when CPUs are overutilized because CASS doesn't clip a CPU's
 * utilization when it eclipses the CPU's capacity.
 *
 * As a superset of capacity aware scheduling, CASS implements a hierarchy of
 * criteria to determine the better CPU to wake a task upon between CPUs that
 * have the same relative utilization. This way, single-core performance,
 * latency, and cache affinity are all optimized where possible.
 *
 * CASS doesn't feature explicit energy awareness but its basic load balancing
 * principle results in decreased overall energy, often better than what is
 * possible with explicit energy awareness. By fairly balancing load based on
 * relative utilization, all CPUs are kept at their lowest P-state necessary to
 * satisfy the overall load at any given moment.
 */

struct cass_cpu_cand {
\tint cpu;
\tunsigned int exit_lat;
\tunsigned long cap;
\tunsigned long cap_max;
\tunsigned long cap_no_therm;
\tunsigned long cap_orig;
\tunsigned long eff_util;
\tunsigned long hard_util;
\tunsigned long util;
};

static __always_inline
void cass_cpu_util(struct cass_cpu_cand *c, int this_cpu, bool sync)
{
\tstruct rq *rq = cpu_rq(c->cpu);
\tstruct cfs_rq *cfs_rq = &rq->cfs;
\tunsigned long est;

\t/* Get this CPU's utilization from CFS tasks */
\tc->util = READ_ONCE(cfs_rq->avg.util_avg);
\tif (sched_feat(UTIL_EST)) {
\t\test = READ_ONCE(cfs_rq->avg.util_est.enqueued);
\t\tif (est > c->util) {
\t\t\t/* Don't deduct @current's util from estimated util */
\t\t\tsync = false;
\t\t\tc->util = est;
\t\t}
\t}

\t/*
\t * Deduct @current's util from this CPU if this is a sync wake, unless
\t * @current is an RT task; RT tasks don't have per-entity load tracking.
\t */
\tif (sync && c->cpu == this_cpu && !rt_task(current))
\t\tc->util -= min(c->util, task_util(current));

\t/* Get the utilization of everything other than CFS tasks */
\tc->hard_util = cpu_util_rt(rq) + cpu_util_dl(rq) + cpu_util_irq(rq);

\t/*
\t * Account for lost capacity due to time spent in RT/DL tasks and IRQs.
\t * Capacity is considered lost to RT tasks even when @p is an RT task in
\t * order to produce consistently balanced task placement results between
\t * CFS and RT tasks when CASS selects a CPU for them.
\t */
\tc->cap = c->cap_max - min(c->hard_util, c->cap_max - 1);

\t/* Get the current capacity with thermal pressure excluded */
\tc->cap_no_therm = c->cap_orig - min(c->hard_util, c->cap_orig - 1);
}

/*
 * Returns true if @c is a CPU with the maximum possible original capacity and
 * there's only one such CPU in the system (i.e., if @c is the prime CPU).
 */
static __always_inline
bool cass_prime_cpu(const struct cass_cpu_cand *c)
{
\t/*
\t * On arm64, the prime CPU is always the last CPU. If it doesn't have
\t * the same original capacity as the prior CPU, then it is prime.
\t */
\treturn c->cpu == nr_cpu_ids - 1 &&
\t       arch_scale_cpu_capacity(nr_cpu_ids - 2) != SCHED_CAPACITY_SCALE;
}

/* Returns true if @a is a better CPU than @b */
static __always_inline
bool cass_cpu_better(const struct cass_cpu_cand *a,
\t\t     const struct cass_cpu_cand *b, unsigned long p_util,
\t\t     unsigned long uc_max, int this_cpu, int prev_cpu,
\t\t     bool sync)
{
#define cass_cmp(a, b) ({ res = (a) - (b); })
#define cass_eq(a, b) ({ res = (a) == (b); })
\tlong res;
\tbool a_fits, b_fits;

\t/* Prefer the CPU that's not overloaded */
\tif (cass_cmp(b->eff_util / b->cap_max, a->eff_util / a->cap_max))
\t\tgoto done;

\t/* Prefer the CPU that's less overloaded if they're both overloaded */
\tif (b->eff_util > b->cap_max && a->eff_util > a->cap_max &&
\t    cass_cmp(b->eff_util * SCHED_CAPACITY_SCALE / b->cap_max,
\t\t     a->eff_util * SCHED_CAPACITY_SCALE / a->cap_max))
\t\tgoto done;

\t/* Prefer smaller CPUs for tasks capped by uclamp_max below Prime */
\tif (uc_max < SCHED_CAPACITY_SCALE) {
\t\tbool a_cap_fits = a->cap_orig >= uc_max;
\t\tbool b_cap_fits = b->cap_orig >= uc_max;

\t\t/* Prefer a CPU that satisfies the cap over one that doesn't */
\t\tif (cass_cmp(a_cap_fits, b_cap_fits))
\t\t\tgoto done;

\t\t/* Among CPUs that satisfy the cap, prefer the smaller one */
\t\tif (a_cap_fits && b_cap_fits &&
\t\t    cass_cmp(b->cap_orig, a->cap_orig))
\t\t\tgoto done;
\t}

\t/* Prefer the CPU that fits the task */
\ta_fits = fits_capacity(p_util, a->cap_max);
\tb_fits = fits_capacity(p_util, b->cap_max);
\tif (cass_cmp(a_fits, b_fits))
\t\tgoto done;

\t/*
\t * If neither CPU fits the task's standalone demand within the 20%
\t * capacity margin (e.g., heavy threads with p_util >= 820), route to
\t * the CPU with higher available capacity (Prime) immediately rather
\t * than letting cass_prime_cpu() block Prime selection.
\t */
\tif (!a_fits && !b_fits && cass_cmp(a->cap_max, b->cap_max))
\t\tgoto done;

\t/*
\t * In full-load scenarios where non-Prime CPUs are busy, prefer the CPU
\t * whose total effective utilization still fits within its capacity
\t * margin. This unlocks Prime sooner under full multi-core load without
\t * waking Prime during light or moderate workloads.
\t */
\tif (cass_cmp(fits_capacity(a->eff_util, a->cap_max),
\t\t     fits_capacity(b->eff_util, b->cap_max)))
\t\tgoto done;

\t/* Prefer the CPU that isn't the single fastest one in the system */
\tif (cass_cmp(cass_prime_cpu(b), cass_prime_cpu(a)))
\t\tgoto done;

\t/* Prefer the CPU with lower relative utilization */
\tif (cass_cmp(b->util, a->util))
\t\tgoto done;

\t/* Prefer the CPU that is idle (only relevant for uclamped tasks) */
\tif (cass_cmp(!!a->exit_lat, !!b->exit_lat))
\t\tgoto done;

\t/* Prefer the current CPU for sync wakes */
\tif (sync && (cass_eq(a->cpu, this_cpu) || !cass_cmp(b->cpu, this_cpu)))
\t\tgoto done;

\t/* Prefer the CPU with higher capacity */
\tif (cass_cmp(a->cap, b->cap))
\t\tgoto done;

\t/* Prefer the CPU with lower idle exit latency */
\tif (cass_cmp(b->exit_lat, a->exit_lat))
\t\tgoto done;

\t/* Prefer the previous CPU */
\tif (cass_eq(a->cpu, prev_cpu) || !cass_cmp(b->cpu, prev_cpu))
\t\tgoto done;

\t/* Prefer the CPU that shares a cache with the previous CPU */
\tif (cass_cmp(cpus_share_cache(a->cpu, prev_cpu),
\t\t     cpus_share_cache(b->cpu, prev_cpu)))
\t\tgoto done;

\t/* @a isn't a better CPU than @b. @res must be <=0 to indicate such. */
done:
\t/* @a is a better CPU than @b if @res is positive */
\treturn res > 0;
}

static int cass_best_cpu(struct task_struct *p, int prev_cpu, bool sync, bool rt)
{
\t/* Initialize @best such that @best always has a valid CPU at the end */
\tstruct cass_cpu_cand cands[2], *best = cands;
\tint this_cpu = raw_smp_processor_id();
\tunsigned long p_util, uc_min, uc_max;
\tbool has_idle = false;
\tint cidx = 0, cpu;

\t/*
\t * Get the utilization and uclamp thresholds for this task. Note that RT
\t * tasks don't have per-entity load tracking.
\t */
\tp_util = rt ? 0 : task_util_est(p);
\tuc_min = uclamp_eff_value(p, UCLAMP_MIN);
\tuc_max = uclamp_eff_value(p, UCLAMP_MAX);

\t/*
\t * Find the best CPU to wake @p on. Although idle_get_state() requires
\t * an RCU read lock, an RCU read lock isn't needed because we're not
\t * preemptible and RCU-sched is unified with normal RCU. Therefore,
\t * non-preemptible contexts are implicitly RCU-safe.
\t *
\t * Note: @curr->cpu must be initialized before this loop ends. This is
\t * necessary to ensure @best->cpu contains a valid CPU upon returning;
\t * otherwise, if only one CPU is allowed and it is skipped before
\t * @curr->cpu is set, then @best->cpu will be garbage.
\t */
\tfor_each_cpu_and(cpu, p->cpus_ptr, cpu_active_mask) {
\t\t/* Use the free candidate slot for @curr */
\t\tstruct cass_cpu_cand *curr = &cands[cidx];
\t\tstruct cpuidle_state *idle_state;
\t\tstruct rq *rq = cpu_rq(cpu);

\t\t/* Get the original, maximum _possible_ capacity of this CPU */
\t\tcurr->cap_orig = arch_scale_cpu_capacity(cpu);

\t\t/* Get the _current_, throttled maximum capacity of this CPU */
\t\tcurr->cap_max = curr->cap_orig - thermal_load_avg(rq);

\t\t/* Prefer the CPU that more closely meets the uclamp minimum */
\t\tif (curr->cap_max < uc_min && curr->cap_max < best->cap_max)
\t\t\tcontinue;

\t\t/*
\t\t * Check if this CPU is idle or only has SCHED_IDLE tasks. For
\t\t * sync wakes, treat the current CPU as idle if @current is the
\t\t * only running task.
\t\t */
\t\tcurr->cpu = cpu;
\t\tif ((sync && cpu == this_cpu && rq->nr_running == 1) ||
\t\t    available_idle_cpu(cpu) || sched_idle_cpu(cpu)) {
\t\t\t/*
\t\t\t * A non-idle candidate may be better for energy
\t\t\t * efficiency when @p is uclamp boosted above @curr's
\t\t\t * minimum capacity, or when the only idle candidate
\t\t\t * found so far is the prime CPU. Otherwise, prefer idle
\t\t\t * candidates.
\t\t\t */
\t\t\tif (!has_idle &&
\t\t\t    uc_min <= arch_scale_min_freq_capacity(cpu) &&
\t\t\t    !cass_prime_cpu(curr)) {
\t\t\t\t/* Discard any previous non-idle candidate */
\t\t\t\tbest = curr;
\t\t\t\thas_idle = true;
\t\t\t}

\t\t\t/* Nonzero exit latency indicates this CPU is idle */
\t\t\tcurr->exit_lat = 1;

\t\t\t/* Add on the actual idle exit latency, if any */
\t\t\tidle_state = idle_get_state(rq);
\t\t\tif (idle_state)
\t\t\t\tcurr->exit_lat += idle_state->exit_latency;
\t\t} else {
\t\t\t/* Skip non-idle CPUs if there's an idle candidate */
\t\t\tif (has_idle)
\t\t\t\tcontinue;

\t\t\t/* Zero exit latency indicates this CPU isn't idle */
\t\t\tcurr->exit_lat = 0;
\t\t}

\t\t/* Get this CPU's capacity and utilization */
\t\tcass_cpu_util(curr, this_cpu, sync);

\t\t/*
\t\t * Add @p's utilization to this CPU if it's not @p's CPU, to
\t\t * find what this CPU's relative utilization would look like if
\t\t * @p were on it.
\t\t */
\t\tif (cpu != task_cpu(p))
\t\t\tcurr->util += p_util;

\t\t/*
\t\t * Calculate the effective utilization for this CPU candidate;
\t\t * i.e., the utilization calculated by the CPU governor. This is
\t\t * needed to evaluate whether or not a throttled CPU is
\t\t * overloaded, since the relative utilization calculation
\t\t * disregards thermal pressure.
\t\t */
\t\tcurr->eff_util =
\t\t\tuclamp_rq_util_with(rq, curr->util, p) + curr->hard_util;

\t\t/* Clamp the utilization to the minimum performance threshold */
\t\tif (curr->util < uc_min)
\t\t\tcurr->util = uc_min;

\t\t/*
\t\t * Calculate the relative utilization for this CPU candidate
\t\t * without thermal pressure included. Thermal pressure needs to
\t\t * be disregarded in order to fairly distribute load such that
\t\t * higher P-states aren't pushed on CPUs that are throttled to a
\t\t * lesser degree. For example, if CPU A were throttled to 50% of
\t\t * its maximum possible capacity, and CASS targeted 20% relative
\t\t * load on all CPUs, CPU A would receive (20% * 50%) = 10% load
\t\t * relative to its maximum possible P-state. This burden would
\t\t * then be redistributed to other CPUs, causing a load imbalance
\t\t * that would reduce CASS's energy efficiency due to
\t\t * disproportionate P-states.
\t\t */
\t\tcurr->util =
\t\t\tcurr->util * SCHED_CAPACITY_SCALE / curr->cap_no_therm;

\t\t/*
\t\t * Check if this CPU is better than the best CPU found so far.
\t\t * If @best == @curr then there's no need to compare them, but
\t\t * cidx still needs to be changed to the other candidate slot.
\t\t */
\t\tif (best == curr ||
\t\t    cass_cpu_better(curr, best, p_util, uc_max, this_cpu,
\t\t\t\t    prev_cpu, sync)) {
\t\t\tbest = curr;
\t\t\tcidx ^= 1;
\t\t}
\t}

\treturn best->cpu;
}

static int cass_select_task_rq(struct task_struct *p, int prev_cpu,
\t\t\t       int wake_flags, bool rt)
{
\tbool sync;

\t/* Don't balance on exec since we don't know what @p will look like */
\tif (wake_flags & SD_BALANCE_EXEC)
\t\treturn prev_cpu;

\t/*
\t * If there aren't any valid CPUs which are active, then just return the
\t * first valid CPU since it's possible for certain types of tasks to run
\t * on inactive CPUs.
\t */
\tif (unlikely(!cpumask_intersects(p->cpus_ptr, cpu_active_mask)))
\t\treturn cpumask_first(p->cpus_ptr);

\t/* cass_best_cpu() needs the CFS task's utilization, so sync it up */
\tif (!rt && !(wake_flags & SD_BALANCE_FORK))
\t\tsync_entity_load_avg(&p->se);

\tsync = (wake_flags & WF_SYNC) && !(current->flags & PF_EXITING);
\treturn cass_best_cpu(p, prev_cpu, sync, rt);
}

static int cass_select_task_rq_fair(struct task_struct *p, int prev_cpu,
\t\t\t\t    int wake_flags)
{
\treturn cass_select_task_rq(p, prev_cpu, wake_flags, false);
}

int cass_select_task_rq_rt(struct task_struct *p, int prev_cpu, int wake_flags);
int cass_select_task_rq_rt(struct task_struct *p, int prev_cpu, int wake_flags)
{
\treturn cass_select_task_rq(p, prev_cpu, wake_flags, true);
}
"""
CASS_RT_H = """\
// SPDX-License-Identifier: GPL-2.0
/*
 * Copyright (C) 2024 Sultan Alsawaf <sultan@kerneltoast.com>.
 */

#ifdef CONFIG_SCHED_CASS
int cass_select_task_rq_rt(struct task_struct *p, int prev_cpu, int wake_flags);

/* Use CASS. A dummy wrapper ensures the replaced function is still "used". */
static inline void *select_task_rq_rt_dummy(void)
{
\treturn (void *)select_task_rq_rt;
}
#define select_task_rq_rt cass_select_task_rq_rt
#endif /* CONFIG_SCHED_CASS */
"""
def replace_once(path: str, old: str, new: str, marker: str) -> None:
    with open(path, "r", encoding="utf-8") as f:
        text = f.read()
    if marker in text:
        print(f"  [skip] {path} already contains '{marker}'")
        return
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"Expected exactly 1 match in {path}, found {count}:\n{old}")
    with open(path, "w", encoding="utf-8") as f:
        f.write(text.replace(old, new, 1))
    print(f"  [ok]   Patched {path}")
def write_exact(path: str, content: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
    print(f"  [ok]   Wrote {path}")
def filter_module_list(path: str, drop_names: set[str]) -> None:
    with open(path, "r", encoding="utf-8") as f:
        lines = f.readlines()
    kept = [l for l in lines if l.strip() not in drop_names]
    removed = len(lines) - len(kept)
    with open(path, "w", encoding="utf-8") as f:
        f.writelines(kept)
    print(f"  [ok]   Cleaned {path} (removed {removed} entries: {sorted(drop_names)})")
def patch_kernel_repo(kdir: str) -> None:
    print(f"\n==> Patching SM8650 kernel repository: {kdir}")
    replace_once(
        os.path.join(kdir, "arch/arm64/include/asm/topology.h"),
        "#define arch_scale_freq_invariant topology_scale_freq_invariant\n",
        "#define arch_scale_freq_invariant topology_scale_freq_invariant\n"
        "#define arch_set_min_freq_scale topology_set_min_freq_scale\n"
        "#define arch_scale_min_freq_capacity topology_get_min_freq_scale\n",
        "arch_scale_min_freq_capacity",
    )
    replace_once(
        os.path.join(kdir, "drivers/base/arch_topology.c"),
        "\tfor_each_cpu(i, cpus)\n"
        "\t\tper_cpu(arch_freq_scale, i) = scale;\n"
        "}\n",
        "\tfor_each_cpu(i, cpus)\n"
        "\t\tper_cpu(arch_freq_scale, i) = scale;\n"
        "}\n\n"
        "DEFINE_PER_CPU(unsigned long, arch_min_freq_scale);\n"
        "EXPORT_PER_CPU_SYMBOL_GPL(arch_min_freq_scale);\n\n"
        "void topology_set_min_freq_scale(const struct cpumask *cpus,\n"
        "\t\t\t\t unsigned long min_freq, unsigned long max_freq)\n"
        "{\n"
        "\tunsigned long scale;\n"
        "\tint i;\n\n"
        "\tif (WARN_ON_ONCE(!max_freq))\n"
        "\t\treturn;\n\n"
        "\tscale = (min_freq * per_cpu(cpu_scale, cpumask_any(cpus))) / max_freq;\n\n"
        "\tfor_each_cpu(i, cpus)\n"
        "\t\tper_cpu(arch_min_freq_scale, i) = scale;\n"
        "}\n",
        "topology_set_min_freq_scale",
    )
    replace_once(
        os.path.join(kdir, "drivers/cpufreq/cpufreq.c"),
        "\tpolicy->min = __resolve_freq(policy, policy->min, CPUFREQ_RELATION_L);\n"
        "\tpolicy->max = __resolve_freq(policy, policy->max, CPUFREQ_RELATION_H);\n"
        "\ttrace_cpu_frequency_limits(policy);\n",
        "\tpolicy->min = __resolve_freq(policy, policy->min, CPUFREQ_RELATION_L);\n"
        "\tpolicy->max = __resolve_freq(policy, policy->max, CPUFREQ_RELATION_H);\n"
        "\ttrace_cpu_frequency_limits(policy);\n\n"
        "\tarch_set_min_freq_scale(policy->related_cpus, policy->min,\n"
        "\t\t\t\tpolicy->cpuinfo.max_freq);\n",
        "arch_set_min_freq_scale",
    )
    replace_once(
        os.path.join(kdir, "include/linux/arch_topology.h"),
        "void topology_set_freq_scale(const struct cpumask *cpus, unsigned long cur_freq,\n"
        "\t\t\t     unsigned long max_freq);\n",
        "void topology_set_freq_scale(const struct cpumask *cpus, unsigned long cur_freq,\n"
        "\t\t\t     unsigned long max_freq);\n\n"
        "DECLARE_PER_CPU(unsigned long, arch_min_freq_scale);\n\n"
        "static inline unsigned long topology_get_min_freq_scale(int cpu)\n"
        "{\n"
        "\treturn per_cpu(arch_min_freq_scale, cpu);\n"
        "}\n\n"
        "void topology_set_min_freq_scale(const struct cpumask *cpus,\n"
        "\t\t\t\t unsigned long min_freq, unsigned long max_freq);\n",
        "topology_get_min_freq_scale",
    )
    replace_once(
        os.path.join(kdir, "include/linux/cpufreq.h"),
        "#ifndef arch_set_freq_scale\n"
        "static __always_inline\n"
        "void arch_set_freq_scale(const struct cpumask *cpus,\n"
        "\t\t\t unsigned long cur_freq,\n"
        "\t\t\t unsigned long max_freq)\n"
        "{\n"
        "}\n"
        "#endif\n",
        "#ifndef arch_set_freq_scale\n"
        "static __always_inline\n"
        "void arch_set_freq_scale(const struct cpumask *cpus,\n"
        "\t\t\t unsigned long cur_freq,\n"
        "\t\t\t unsigned long max_freq)\n"
        "{\n"
        "}\n"
        "#endif\n"
        "#ifndef arch_set_min_freq_scale\n"
        "static __always_inline\n"
        "void arch_set_min_freq_scale(const struct cpumask *cpus,\n"
        "\t\t\t     unsigned long min_freq,\n"
        "\t\t\t     unsigned long max_freq)\n"
        "{\n"
        "}\n"
        "#endif\n",
        "arch_set_min_freq_scale",
    )
    replace_once(
        os.path.join(kdir, "kernel/sched/sched.h"),
        "static __always_inline\n"
        "unsigned long arch_scale_freq_capacity(int cpu)\n"
        "{\n"
        "\treturn SCHED_CAPACITY_SCALE;\n"
        "}\n"
        "#endif\n",
        "static __always_inline\n"
        "unsigned long arch_scale_freq_capacity(int cpu)\n"
        "{\n"
        "\treturn SCHED_CAPACITY_SCALE;\n"
        "}\n"
        "#endif\n\n"
        "#ifndef arch_scale_min_freq_capacity\n"
        "static __always_inline\n"
        "unsigned long arch_scale_min_freq_capacity(int cpu)\n"
        "{\n"
        "\treturn 0;\n"
        "}\n"
        "#endif\n",
        "arch_scale_min_freq_capacity",
    )
    replace_once(
        os.path.join(kdir, "init/Kconfig"),
        "\t  If unsure, say N here.\n\n"
        "config SCHED_AUTOGROUP\n",
        "\t  If unsure, say N here.\n\n"
        "config SCHED_CASS\n"
        "\tbool \"Capacity Aware Superset Scheduler\"\n"
        "\tdepends on SMP\n"
        "\tdefault y\n"
        "\thelp\n"
        "\t  This enables the Capacity Aware Superset Scheduler (CASS), which\n"
        "\t  optimizes runqueue selection of CFS and RT tasks across asymmetric\n"
        "\t  ARM big.LITTLE / DynamIQ CPUs with full-load Prime core unlocking.\n\n"
        "config SCHED_AUTOGROUP\n",
        "config SCHED_CASS",
    )
    write_exact(os.path.join(kdir, "kernel/sched/cass.c"), CASS_C)
    write_exact(os.path.join(kdir, "kernel/sched/cass_rt.h"), CASS_RT_H)
    replace_once(
        os.path.join(kdir, "kernel/sched/fair.c"),
        "\treturn rr_interval;\n"
        "}\n\n"
        "/*\n"
        " * All the scheduling class methods:\n"
        " */\n"
        "DEFINE_SCHED_CLASS(fair) = {\n",
        "\treturn rr_interval;\n"
        "}\n\n"
        "#ifdef CONFIG_SCHED_CASS\n"
        "#include \"cass.c\"\n\n"
        "/* Use CASS. A dummy wrapper ensures the replaced function is still \"used\". */\n"
        "static inline void *select_task_rq_fair_dummy(void)\n"
        "{\n"
        "\treturn (void *)select_task_rq_fair;\n"
        "}\n"
        "#define select_task_rq_fair cass_select_task_rq_fair\n"
        "#endif /* CONFIG_SCHED_CASS */\n\n"
        "/*\n"
        " * All the scheduling class methods:\n"
        " */\n"
        "DEFINE_SCHED_CLASS(fair) = {\n",
        "CONFIG_SCHED_CASS",
    )
    replace_once(
        os.path.join(kdir, "kernel/sched/rt.c"),
        "\tif (task->policy == SCHED_RR)\n"
        "\t\treturn sched_rr_timeslice;\n"
        "\telse\n"
        "\t\treturn 0;\n"
        "}\n\n"
        "DEFINE_SCHED_CLASS(rt) = {\n",
        "\tif (task->policy == SCHED_RR)\n"
        "\t\treturn sched_rr_timeslice;\n"
        "\telse\n"
        "\t\treturn 0;\n"
        "}\n\n"
        "#include \"cass_rt.h\"\n"
        "DEFINE_SCHED_CLASS(rt) = {\n",
        "cass_rt.h",
    )
    replace_once(
        os.path.join(kdir, "kernel/sched/core.c"),
        "static unsigned int sysctl_sched_uclamp_util_min_rt_default = SCHED_CAPACITY_SCALE;\n",
        "static unsigned int sysctl_sched_uclamp_util_min_rt_default = 0;\n",
        "sysctl_sched_uclamp_util_min_rt_default = 0;",
    )
    replace_once(
        os.path.join(kdir, "drivers/cpufreq/qcom-cpufreq-hw.c"),
        "\tpolicy->driver_data = data;\n\tpolicy->dvfs_possible_from_any_cpu = true;\n",
        "\tpolicy->driver_data = data;\n\tpolicy->dvfs_possible_from_any_cpu = true;\n\tpolicy->transition_delay_us = 500;\n",
        "policy->transition_delay_us = 500;",
    )
    cfg_path = os.path.join(kdir, "arch/arm64/configs/vendor/pineapple_GKI.config")
    with open(cfg_path, "r", encoding="utf-8") as f:
        cfg = f.read()
    cfg = cfg.replace("CONFIG_QCOM_HUNG_TASK_ENH=m", "# CONFIG_QCOM_HUNG_TASK_ENH is not set")
    cfg = cfg.replace("CONFIG_SCHED_WALT=m", "# CONFIG_SCHED_WALT is not set")
    if "CONFIG_SCHED_CASS=y" not in cfg:
        cfg = cfg.replace(
            "# CONFIG_SCHED_WALT is not set",
            "CONFIG_SCHED_CASS=y\n# CONFIG_SCHED_WALT is not set",
        )
    with open(cfg_path, "w", encoding="utf-8") as f:
        f.write(cfg)
    print(f"  [ok]   Updated {cfg_path}")
    filter_module_list(
        os.path.join(kdir, "modules.vendor_boot.list.msm.pineapple"),
        {"sched-walt.ko"},
    )
    filter_module_list(
        os.path.join(kdir, "modules.recovery.list.msm.pineapple"),
        {"sched-walt.ko", "hung_task_enh.ko"},
    )
    filter_module_list(
        os.path.join(kdir, "modules.vendor_dlkm.list.msm.pineapple"),
        {"hung_task_enh.ko"},
    )
    filter_module_list(
        os.path.join(kdir, "modules.list.msm.pineapple"),
        {"sched-walt.ko", "sched-walt-debug.ko"},
    )
def patch_devicetrees_repo(dtdir: str) -> None:
    print(f"\n==> Patching SM8650 devicetrees repository: {dtdir}")
    dtsi_path = os.path.join(dtdir, "qcom/pineapple.dtsi")
    with open(dtsi_path, "r", encoding="utf-8") as f:
        dts = f.read()
    dcvsh_block = (
        "\t\tclocks = <&rpmhcc RPMH_CXO_CLK>, <&gcc GCC_GPLL0>;\n"
        "\t\tclock-names = \"xo\", \"alternate\";\n"
        "\t\tinterrupts = <GIC_SPI 30 IRQ_TYPE_LEVEL_HIGH>,\n"
        "\t\t\t     <GIC_SPI 31 IRQ_TYPE_LEVEL_HIGH>,\n"
        "\t\t\t     <GIC_SPI 19 IRQ_TYPE_LEVEL_HIGH>,\n"
        "\t\t\t     <GIC_SPI 738 IRQ_TYPE_LEVEL_HIGH>;\n"
        "\t\tinterrupt-names = \"dcvsh0_int\",\n"
        "\t\t\t\t  \"dcvsh1_int\",\n"
        "\t\t\t\t  \"dcvsh2_int\",\n"
        "\t\t\t\t  \"dcvsh3_int\";\n"
        "\t\t#freq-domain-cells = <1>;\n"
    )
    dcvsh_clean = (
        "\t\tclocks = <&rpmhcc RPMH_CXO_CLK>, <&gcc GCC_GPLL0>;\n"
        "\t\tclock-names = \"xo\", \"alternate\";\n"
        "\t\t#freq-domain-cells = <1>;\n"
    )
    if "dcvsh0_int" in dts:
        if dts.count(dcvsh_block) != 1:
            raise RuntimeError("Unexpected cpufreq_hw dcvsh IRQ block layout in qcom/pineapple.dtsi")
        dts = dts.replace(dcvsh_block, dcvsh_clean, 1)
        print("  [ok]   Disabled dcvsh0_int..dcvsh3_int IRQs in qcom/pineapple.dtsi")
    else:
        print("  [skip] dcvsh IRQs already removed from qcom/pineapple.dtsi")
    cpu_caps = [
        ("CPU0: cpu@0", "capacity-dmips-mhz = <1024>;", "capacity-dmips-mhz = <488>;"),
        ("CPU1: cpu@100", "capacity-dmips-mhz = <1024>;", "capacity-dmips-mhz = <488>;"),
        ("CPU2: cpu@200", "capacity-dmips-mhz = <1792>;", "capacity-dmips-mhz = <980>;"),
        ("CPU3: cpu@300", "capacity-dmips-mhz = <1792>;", "capacity-dmips-mhz = <980>;"),
        ("CPU4: cpu@400", "capacity-dmips-mhz = <1792>;", "capacity-dmips-mhz = <983>;"),
        ("CPU5: cpu@500", "capacity-dmips-mhz = <1792>;", "capacity-dmips-mhz = <983>;"),
        ("CPU6: cpu@600", "capacity-dmips-mhz = <1792>;", "capacity-dmips-mhz = <983>;"),
        ("CPU7: cpu@700", "capacity-dmips-mhz = <1894>;", "capacity-dmips-mhz = <1024>;"),
    ]
    for label, old_cap, new_cap in cpu_caps:
        pos = dts.find(label)
        if pos == -1:
            raise RuntimeError(f"Could not find {label} in qcom/pineapple.dtsi")
        end_pos = dts.find("\n\t\t};\n", pos)
        node = dts[pos:end_pos]
        if new_cap in node:
            continue
        if old_cap not in node:
            raise RuntimeError(f"Unexpected capacity-dmips-mhz inside {label}")
        dts = dts[:pos] + node.replace(old_cap, new_cap, 1) + dts[end_pos:]
    print("  [ok]   Calibrated CPU0..CPU7 capacity-dmips-mhz (<488>/<980>/<983>/<1024>)")
    old_map = (
        "\t\tcpu-map {\n"
        "\t\t\tcluster0 {\n"
        "\t\t\t\tcore0 {\n"
        "\t\t\t\t\tcpu = <&CPU0>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore1 {\n"
        "\t\t\t\t\tcpu = <&CPU1>;\n"
        "\t\t\t\t};\n"
        "\t\t\t};\n"
        "\n"
        "\t\t\tcluster1 {\n"
        "\t\t\t\tcore0 {\n"
        "\t\t\t\t\tcpu = <&CPU2>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore1 {\n"
        "\t\t\t\t\tcpu = <&CPU3>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore2 {\n"
        "\t\t\t\t\tcpu = <&CPU4>;\n"
        "\t\t\t\t};\n"
        "\t\t\t};\n"
        "\n"
        "\t\t\tcluster2 {\n"
        "\t\t\t\tcore0 {\n"
        "\t\t\t\t\tcpu = <&CPU5>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore1 {\n"
        "\t\t\t\t\tcpu = <&CPU6>;\n"
        "\t\t\t\t};\n"
        "\t\t\t};\n"
        "\t\t\tcluster3 {\n"
        "\t\t\t\tcore0 {\n"
        "\t\t\t\t\tcpu = <&CPU7>;\n"
        "\t\t\t\t};\n"
        "\t\t\t};\n"
        "\t\t};\n"
    )
    new_map = (
        "\t\tcpu-map {\n"
        "\t\t\tcluster0 {\n"
        "\t\t\t\tcore0 {\n"
        "\t\t\t\t\tcpu = <&CPU0>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore1 {\n"
        "\t\t\t\t\tcpu = <&CPU1>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore2 {\n"
        "\t\t\t\t\tcpu = <&CPU2>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore3 {\n"
        "\t\t\t\t\tcpu = <&CPU3>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore4 {\n"
        "\t\t\t\t\tcpu = <&CPU4>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore5 {\n"
        "\t\t\t\t\tcpu = <&CPU5>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore6 {\n"
        "\t\t\t\t\tcpu = <&CPU6>;\n"
        "\t\t\t\t};\n"
        "\t\t\t\tcore7 {\n"
        "\t\t\t\t\tcpu = <&CPU7>;\n"
        "\t\t\t\t};\n"
        "\t\t\t};\n"
        "\t\t};\n"
    )
    if "\t\t\tcluster1 {\n" in dts:
        if dts.count(old_map) != 1:
            raise RuntimeError("Unexpected cpu-map layout in qcom/pineapple.dtsi")
        dts = dts.replace(old_map, new_map, 1)
        print("  [ok]   Unified DynamIQ single-LLC cluster0 cpu-map in qcom/pineapple.dtsi")
    else:
        print("  [skip] cpu-map already unified in qcom/pineapple.dtsi")
    with open(dtsi_path, "w", encoding="utf-8") as f:
        f.write(dts)
def main() -> int:
    parser = argparse.ArgumentParser(description="Apply SM8650 CASS + DCVSH IRQ optimizations.")
    parser.add_argument(
        "--rom-root",
        default=os.path.expanduser("~/crdroid17"),
        help="Path to crDroid 17.0 tree root (default: ~/crdroid17)",
    )
    parser.add_argument("--kernel-dir", default=None, help="Override path to kernel/oneplus/sm8650")
    parser.add_argument("--dt-dir", default=None, help="Override path to kernel/oneplus/sm8650-devicetrees")
    args = parser.parse_args()
    kdir = args.kernel_dir or os.path.join(args.rom_root, "kernel/oneplus/sm8650")
    dtdir = args.dt_dir or os.path.join(args.rom_root, "kernel/oneplus/sm8650-devicetrees")
    if not os.path.isdir(kdir):
        sys.stderr.write(f"ERROR: Kernel repo not found at {kdir}\n")
        return 1
    if not os.path.isdir(dtdir):
        sys.stderr.write(f"ERROR: Devicetrees repo not found at {dtdir}\n")
        return 1
    patch_kernel_repo(kdir)
    patch_devicetrees_repo(dtdir)
    print("\nSUCCESS: All SM8650 CASS + Prime Full-Load + DCVSH IRQ patches applied cleanly!")
    return 0
if __name__ == "__main__":
    sys.exit(main())
