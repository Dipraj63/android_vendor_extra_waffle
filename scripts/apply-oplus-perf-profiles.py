#!/usr/bin/env python3
"""Idempotently apply Fix 04 (OplusPerfProfiles + Power HAL + SELinux) into hardware/oplus."""

from pathlib import Path
import shutil
import sys


def ensure_lines(file_path: Path, lines_to_add: list[str], header: str | None = None) -> None:
    text = file_path.read_text(encoding="utf-8")
    missing = [ln for ln in lines_to_add if ln not in text]
    if not missing:
        return
    if not text.endswith("\n"):
        text += "\n"
    if header and header not in text:
        text += f"\n{header}\n"
    for ln in missing:
        text += f"{ln}\n"
    file_path.write_text(text, encoding="utf-8")


def main() -> int:
    repo_root = Path(__file__).resolve().parent.parent
    src_root = repo_root / "fixes" / "04-oplus-perf-profiles" / "hardware_oplus"

    if len(sys.argv) > 1:
        hw_oplus = Path(sys.argv[1]).resolve()
    else:
        # Default when vendor/extra lives inside <rom_root>/vendor/extra
        hw_oplus = repo_root.parent.parent / "hardware" / "oplus"

    if not (hw_oplus / "power" / "Android.bp").is_file():
        print(f"ERROR: hardware/oplus not found at {hw_oplus}", file=sys.stderr)
        return 1

    # 1. Copy packages/PerfProfiles cleanly
    dst_pkg = hw_oplus / "packages" / "PerfProfiles"
    if dst_pkg.exists():
        shutil.rmtree(dst_pkg)
    shutil.copytree(src_root / "packages" / "PerfProfiles", dst_pkg)
    (dst_pkg / "Android.bp.tmpl").rename(dst_pkg / "Android.bp")

    # 2. Copy updated power/power-mode.cpp
    shutil.copy2(src_root / "power" / "power-mode.cpp", hw_oplus / "power" / "power-mode.cpp")

    # 3. Copy private perf_app.te
    shutil.copy2(
        src_root / "sepolicy" / "qti" / "private" / "perf_app.te",
        hw_oplus / "sepolicy" / "qti" / "private" / "perf_app.te",
    )

    # 4. Update SELinux contexts & rules idempotently
    ensure_lines(
        hw_oplus / "sepolicy" / "qti" / "private" / "seapp_contexts",
        [
            "user=_app isPrivApp=true seinfo=platform name=org.lineageos.settings.perf domain=perf_app type=app_data_file levelFrom=user"
        ],
    )

    ensure_lines(
        hw_oplus / "sepolicy" / "qti" / "private" / "property_contexts",
        ["sys.oplus.perf.                 u:object_r:exported_system_prop:s0"],
        header="# Performance Profiles",
    )

    ensure_lines(
        hw_oplus / "sepolicy" / "qti" / "vendor" / "property.te",
        ["vendor_internal_prop(vendor_oplus_perf_prop)"],
        header="# Performance Profiles",
    )

    ensure_lines(
        hw_oplus / "sepolicy" / "qti" / "vendor" / "property_contexts",
        ["vendor.oplus.perf.              u:object_r:vendor_oplus_perf_prop:s0"],
        header="# Performance Profiles",
    )

    ensure_lines(
        hw_oplus / "sepolicy" / "qti" / "vendor" / "hal_power_default.te",
        ["set_prop(hal_power_default, vendor_oplus_perf_prop)"],
    )

    ensure_lines(
        hw_oplus / "sepolicy" / "qti" / "vendor" / "vendor_qti_init_shell.te",
        [
            "allow vendor_qti_init_shell vendor_sysfs_scsi_host:file rw_file_perms;",
            "r_dir_file(vendor_qti_init_shell, sysfs_thermal)",
            "allow vendor_qti_init_shell sysfs_thermal:file w_file_perms;",
            "allow vendor_qti_init_shell sysfs_thermal:lnk_file r_file_perms;",
            "r_dir_file(vendor_qti_init_shell, vendor_sysfs_graphics)",
            "allow vendor_qti_init_shell vendor_sysfs_graphics:file w_file_perms;",
            "get_prop(vendor_qti_init_shell, exported_system_prop)",
            "set_prop(vendor_qti_init_shell, vendor_oplus_perf_prop)",
        ],
    )

    print(f"OK: Fix 04 applied cleanly to {hw_oplus}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
