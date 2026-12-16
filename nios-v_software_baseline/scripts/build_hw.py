#!/usr/bin/env python3
"""build_hw.py - build the Nios V/m system and its FPGA image (software baseline).

    python nios-v_software_baseline/scripts/build_hw.py [--no-compile]

  1. qsys-script   hw/niosv_sys.tcl   -> hw/niosv_sys.qsys
  2. qsys-generate                    -> hw/niosv_sys/ (HDL) + hw/niosv_sys.sopcinfo
  3. quartus_sh -t scripts/setup_project.tcl  (project niosv_baseline)
  4. quartus_sh --flow compile        -> output_files/niosv_baseline.sof (~2 min)
"""
import argparse
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
Q = Path(r"D:\Quartus_Prime_Lite\quartus")


def run(cmd):
    print("+", " ".join(str(c) for c in cmd), flush=True)
    r = subprocess.run([str(c) for c in cmd], cwd=ROOT, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace")
    if r.returncode != 0:
        print(r.stdout[-4000:])
        sys.exit(f"build_hw: command failed ({r.returncode})")
    return r.stdout


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--no-compile", action="store_true", help="stop after the project setup")
    args = ap.parse_args()

    qsys = ROOT / "hw" / "niosv_sys.qsys"
    qsys.unlink(missing_ok=True)                      # the script creates the system from scratch
    run([Q / "sopc_builder" / "bin" / "qsys-script.exe", "--script=hw/niosv_sys.tcl"])
    run([Q / "sopc_builder" / "bin" / "qsys-generate.exe", "hw/niosv_sys.qsys",
         "--synthesis=VERILOG", "--output-directory=hw/niosv_sys",
         "--family=Cyclone IV E", "--part=EP4CE22F17C6"])
    run([Q / "bin64" / "quartus_sh.exe", "-t", "scripts/setup_project.tcl"])
    if args.no_compile:
        return
    run([Q / "bin64" / "quartus_sh.exe", "--flow", "compile", "niosv_baseline"])
    print("build_hw: OK  output_files/niosv_baseline.sof")


if __name__ == "__main__":
    main()
