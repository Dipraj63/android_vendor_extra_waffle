#!/usr/bin/env python3
"""Idempotently disable SM8650 DCVSH hardware throttle IRQs and raise CPU7/DDR/GPU soft pre-trips."""

import argparse
import os
import re

DCVSH_OLD = (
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
DCVSH_NEW = (
    "\t\tclocks = <&rpmhcc RPMH_CXO_CLK>, <&gcc GCC_GPLL0>;\n"
    "\t\tclock-names = \"xo\", \"alternate\";\n"
    "\t\t#freq-domain-cells = <1>;\n"
)


def raise_soft_trips(ttxt: str) -> tuple[str, int]:
    """Raise 90C cpu7_mon_trip1 / ddr_config0 and 95C gpu0..7_tj_cfg soft pre-trips to 105C,
    leaving 108C/110C/115C/125C hardware emergency safety trips completely untouched."""
    pat = re.compile(
        r"((?:cpu7_mon_trip1:\s*cpu7-mon-trip|ddr_config0:\s*ddr0-config|gpu[0-7]_tj_cfg:\s*tj_cfg)\s*\{\s*\n\s*temperature\s*=\s*<)(?:90000|95000|102000)(>;)"
    )
    return pat.subn(r"\g<1>105000\g<2>", ttxt)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom-root", required=True)
    args = ap.parse_args()

    dt_root = os.path.join(args.rom_root, "kernel/oneplus/sm8650-devicetrees/qcom")

    pineapple_dtsi = os.path.join(dt_root, "pineapple.dtsi")
    txt = open(pineapple_dtsi, "r", encoding="utf-8").read()
    if "dcvsh0_int" not in txt:
        print(f"  [skip] {pineapple_dtsi} already has dcvsh IRQs disabled")
    else:
        assert txt.count(DCVSH_OLD) == 1
        open(pineapple_dtsi, "w", encoding="utf-8").write(txt.replace(DCVSH_OLD, DCVSH_NEW, 1))
        print(f"  [ok]   Disabled dcvsh0_int..dcvsh3_int in {pineapple_dtsi}")

    thermal_dtsi = os.path.join(dt_root, "pineapple-thermal.dtsi")
    if os.path.isfile(thermal_dtsi):
        ttxt = open(thermal_dtsi, "r", encoding="utf-8").read()
        new_txt, count = raise_soft_trips(ttxt)
        if count > 0 and new_txt != ttxt:
            open(thermal_dtsi, "w", encoding="utf-8").write(new_txt)
            print(f"  [ok]   Raised {count} CPU7/DDR/GPU 90-95C soft pre-trips -> 105C in {thermal_dtsi}")
        else:
            print(f"  [skip] {thermal_dtsi} already has 105C CPU7/DDR/GPU soft pre-trips")


if __name__ == "__main__":
    main()
