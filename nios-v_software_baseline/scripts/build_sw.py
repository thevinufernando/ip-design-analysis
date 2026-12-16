#!/usr/bin/env python3
"""build_sw.py - build the Nios V/m multiplication benchmark (command-line flow).

    python nios-v_software_baseline/scripts/build_sw.py

  1. niosv-bsp  : HAL BSP from hw/niosv_sys.sopcinfo -> sw/bsp  (settings below)
  2. niosv-app  : application CMake project from sw/src  -> sw/app
  3. cmake/make : Release build (-O2, -march=rv32i -mabi=ilp32 from the BSP) -> sw/build/app.elf
  4. checks     : disassembly must contain NO mul/mulh*/div*/rem* instruction;
                  prints the code size (must fit the 32 KB on-chip RAM).

The generated folders (sw/bsp, sw/app, sw/build) are build products (.gitignore).
The app can be imported into RiscFree (File > Import > Nios V CMake Project).
"""
import re
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]           # nios-v_software_baseline/
QROOT = Path(r"D:\Quartus_Prime_Lite")
NIOSV_BIN = QROOT / "niosv" / "bin"
TOOLCHAIN = QROOT / "riscfree" / "toolchain" / "riscv32-unknown-elf" / "bin"
BUILD_TOOLS = [QROOT / "riscfree" / "build_tools" / "bin",
               QROOT / "riscfree" / "build_tools" / "cmake" / "bin"]

# BSP settings that matter for clean cycle measurements
BSP_SETTINGS = {
    "hal.sys_clk_timer": "none",                         # no periodic tick interrupt
    "hal.timestamp_timer": "none",
    "hal.enable_reduced_device_drivers": "true",         # polled JTAG UART, smaller code
    "hal.make.enable_cflag_fstack_protector_strong": "false",  # no canary code in sa_* routines
    "hal.enable_c_plus_plus": "false",
    "hal.enable_clean_exit": "false",
    "hal.enable_exit": "false",
}
FORBIDDEN = re.compile(r"\t(mul|mulh|mulhsu|mulhu|div|divu|rem|remu)\s")


def tool_env():
    """The environment niosv-shell would give (niosv-shell-files/main.py):
    Nios V tools, Quartus, RiscFree toolchain/build tools and the Ashling GDB
    server (niosv-download needs ash-riscv-gdb-server on PATH)."""
    env = os.environ.copy()
    extra = [NIOSV_BIN, QROOT / "syscon" / "bin", QROOT / "qsys" / "bin",
             QROOT / "quartus" / "bin64", *BUILD_TOOLS, TOOLCHAIN,
             QROOT / "riscfree" / "RiscFree",
             QROOT / "riscfree" / "debugger" / "gdbserver-riscv"]
    env["PATH"] = os.pathsep.join([str(p) for p in extra] + [env.get("PATH", "")])
    env["QUARTUS_ROOTDIR"] = str(QROOT / "quartus")
    env["SOPC_KIT_NIOS2"] = str(QROOT / "nios2eds")
    return env


def run(cmd, env, cwd=ROOT):
    # Windows CreateProcess searches the PARENT's PATH, not env["PATH"]:
    # resolve bare tool names (cmake, make) against the tool PATH ourselves.
    exe = shutil.which(str(cmd[0]), path=env["PATH"]) or str(cmd[0])
    cmd = [exe] + list(cmd[1:])
    print("+", " ".join(str(c) for c in cmd), flush=True)
    r = subprocess.run([str(c) for c in cmd], cwd=cwd, env=env,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       text=True, encoding="utf-8", errors="replace")
    if r.returncode != 0:
        print(r.stdout[-4000:])
        sys.exit(f"build_sw: command failed ({r.returncode})")
    return r.stdout


def main():
    env = tool_env()
    sopc = ROOT / "hw" / "niosv_sys.sopcinfo"
    if not sopc.exists():
        sys.exit("build_sw: hw/niosv_sys.sopcinfo missing - run scripts/build_hw.py first")

    # 1. BSP (always regenerated from scratch so settings are reproducible)
    bsp = ROOT / "sw" / "bsp"
    if bsp.exists():
        shutil.rmtree(bsp)
    bsp.mkdir(parents=True)
    cmd = [NIOSV_BIN / "niosv-bsp.exe", "-c", f"-s={sopc}", "-t=hal"]
    for k, v in BSP_SETTINGS.items():
        cmd.append(f"--cmd=set_setting {k} {v}")
    cmd.append(bsp / "settings.bsp")
    run(cmd, env)

    # 2. application project
    app = ROOT / "sw" / "app"
    if app.exists():
        shutil.rmtree(app)
    run([NIOSV_BIN / "niosv-app.exe", f"-a={app}", f"-b={bsp}", f"-s={ROOT / 'sw' / 'src'}"], env)

    # 3. cmake + make (Release = -O2)
    build = ROOT / "sw" / "build"
    if build.exists():
        shutil.rmtree(build)
    run(["cmake", "-G", "Unix Makefiles", "-DCMAKE_BUILD_TYPE=Release",
         "-B", build, "-S", app], env)
    run(["make", "-C", build, "-j4"], env)

    elfs = sorted(build.glob("*.elf"))
    if not elfs:
        sys.exit("build_sw: no .elf produced")
    elf = elfs[0]

    # 4. checks: no M-extension instruction anywhere in the image
    dis = run([TOOLCHAIN / "riscv32-unknown-elf-objdump.exe", "-d", elf], env)
    (build / "app.dis").write_text(dis, encoding="utf-8")
    bad = [l for l in dis.splitlines() if FORBIDDEN.search(l)]
    if bad:
        print("\n".join(bad[:20]))
        sys.exit(f"build_sw: {len(bad)} multiply/divide instructions found - not an RV32I-only image")
    libcalls = sorted(set(re.findall(r"<(__mul[sd]i3|__umulsidi3)>:", dis)))
    size = run([TOOLCHAIN / "riscv32-unknown-elf-size.exe", elf], env)
    print(size.strip())
    print(f"build_sw: OK  {elf.relative_to(ROOT)}  (no M-extension instructions; "
          f"libgcc routines present: {', '.join(libcalls) or 'none'})")


if __name__ == "__main__":
    main()
