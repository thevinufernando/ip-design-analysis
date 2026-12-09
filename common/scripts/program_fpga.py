#!/usr/bin/env python3
"""
program_fpga.py - download a .sof into the DE0-Nano FPGA over the USB-Blaster.

  python common/scripts/program_fpga.py path/to/design.sof [--cable "USB-Blaster [USB-0]"]

The configuration is volatile (lost at power-off); nothing is written to the
board's EPCS flash.
"""
from __future__ import annotations

import argparse
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from eda_env import quartus_exe  # noqa: E402


def program(sof: Path, cable: str = "USB-Blaster [USB-0]", quiet: bool = True) -> None:
    sof = sof.resolve()
    if not sof.exists():
        raise FileNotFoundError(sof)
    p = subprocess.run([quartus_exe("quartus_pgm"), "-c", cable, "-m", "JTAG", "-o", f"p;{sof}"],
                       capture_output=True, text=True)
    if p.returncode != 0:
        raise RuntimeError(f"quartus_pgm failed:\n{p.stdout}\n{p.stderr}")
    if not quiet:
        print(p.stdout)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("sof", type=Path)
    ap.add_argument("--cable", default="USB-Blaster [USB-0]")
    args = ap.parse_args()
    program(args.sof, args.cable, quiet=False)
    print(f"programmed {args.sof}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
