#!/usr/bin/env python3
"""Summarise a Yosys 'stat' report for Xilinx 7-series (LUTs, FFs, RAMs)."""
import re
import sys

for path in sys.argv[1:]:
    text = open(path).read()
    cells = {k: int(v) for k, v in re.findall(r"^\s+(\w+)\s+(\d+)$", text, re.M)}
    luts = sum(v for k, v in cells.items() if re.fullmatch(r"LUT\d", k))
    ffs = sum(v for k, v in cells.items() if k.startswith("FD"))
    lutram = cells.get("RAM32M", 0) + cells.get("RAM64M", 0)
    bram = cells.get("RAMB36E1", 0) + cells.get("RAMB18E1", 0)
    print(f"{path}: LUTs={luts} FFs={ffs} LUTRAM(RAM32M)={lutram} BRAM36={cells.get('RAMB36E1', 0)}"
          f" CARRY4={cells.get('CARRY4', 0)}")
