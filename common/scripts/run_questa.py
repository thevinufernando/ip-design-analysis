#!/usr/bin/env python3
"""
run_questa.py - batch Questa regression runner used by every IP project.

Each simulation folder contains a ``sim.json`` describing its testbenches:

    {
      "results": "../results/sim_summary.csv",       # relative to sim dir
      "testbenches": {
        "tb_name": {
          "sources": ["../rtl/x.sv", "tb/tb_name.sv"], # relative to sim dir
          "top": "tb_name",
          "defines": {"FOO": 1},                       # optional +define+
          "libs": ["altera_mf_ver"],                   # optional extra vsim -L libraries
          "sweep": {"WIDTH": [8, 16], "SIGNED": [0, 1]} # -G overrides
        }
      }
    }

For every testbench the sources are compiled once into ``<sim>/work`` and the
top is simulated in batch mode for every combination of the sweep values.
A run passes when the transcript contains ``TEST PASSED`` (and no
``TEST FAILED`` / fatal errors).  A summary is merged into the results CSV.

Usage examples (from the repository root):
    python common/scripts/run_questa.py multiplier/shift_and_add_core/sim
    python common/scripts/run_questa.py multiplier/shift_and_add_core/sim --set WIDTH=8,16 --set ARCH=1
    python common/scripts/run_questa.py common/sim --tb tb_bench_core
"""
from __future__ import annotations

import argparse
import csv
import datetime as _dt
import itertools
import json
import re
import subprocess
import sys
import time
from pathlib import Path

from eda_env import ensure_license_env

PASS_RE = re.compile(r"TEST PASSED.*?vectors=(\d+)\s+errors=(\d+)")
FAIL_RE = re.compile(r"TEST FAILED.*?vectors=(\d+)\s+errors=(\d+)")
ERR_RE = re.compile(r"^\*\* (Error|Fatal)", re.MULTILINE)


def run(cmd: list[str], cwd: Path, log: Path | None = None, timeout: int | None = None):
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout)
    out = proc.stdout + proc.stderr
    if log is not None:
        log.parent.mkdir(parents=True, exist_ok=True)
        log.write_text(out, encoding="utf-8")
    return proc.returncode, out


def parse_overrides(items: list[str]) -> dict[str, list[str]]:
    res: dict[str, list[str]] = {}
    for it in items or []:
        if "=" not in it:
            raise SystemExit(f"--set expects NAME=v1,v2 (got {it!r})")
        k, v = it.split("=", 1)
        res[k.strip()] = [x.strip() for x in v.split(",") if x.strip()]
    return res


def merge_results(csv_path: Path, rows: list[dict]) -> None:
    fields = ["testbench", "params", "status", "vectors", "errors", "runtime_s", "timestamp"]
    existing: dict[tuple, dict] = {}
    if csv_path.exists():
        with csv_path.open(newline="", encoding="utf-8") as f:
            for r in csv.DictReader(f):
                existing[(r["testbench"], r["params"])] = r
    for r in rows:
        existing[(r["testbench"], r["params"])] = r
    csv_path.parent.mkdir(parents=True, exist_ok=True)
    with csv_path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields)
        w.writeheader()
        for key in sorted(existing):
            w.writerow({k: existing[key].get(k, "") for k in fields})


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("sim_dir", type=Path, help="folder containing sim.json")
    ap.add_argument("--tb", action="append", help="run only these testbenches")
    ap.add_argument("--set", action="append", default=[], metavar="NAME=V1,V2",
                    help="restrict/override sweep values of a parameter")
    ap.add_argument("--timeout", type=int, default=1800, help="per-simulation timeout [s]")
    ap.add_argument("--no-csv", action="store_true", help="do not update the results CSV")
    args = ap.parse_args()

    sim_dir = args.sim_dir.resolve()
    cfg = json.loads((sim_dir / "sim.json").read_text(encoding="utf-8"))
    overrides = parse_overrides(args.set)
    ensure_license_env()

    work = sim_dir / "work"
    logs = work / "logs"
    rows: list[dict] = []
    n_fail = 0

    for tb_name, tb in cfg["testbenches"].items():
        if args.tb and tb_name not in args.tb:
            continue
        lib = f"work_{tb_name}"
        print(f"=== {tb_name}: compiling")
        work.mkdir(exist_ok=True)
        run(["vlib", lib], cwd=work)
        srcs = [str((sim_dir / s).resolve()) for s in tb["sources"]]
        defines = [f"+define+{k}={v}" for k, v in tb.get("defines", {}).items()]
        rc, out = run(["vlog", "-sv", "-work", lib, "-timescale", "1ns/1ps", *defines, *srcs],
                      cwd=work, log=logs / f"{tb_name}_vlog.log")
        if rc != 0 or ERR_RE.search(out):
            print(out)
            print(f"!!! {tb_name}: compilation FAILED (see {logs / (tb_name + '_vlog.log')})")
            n_fail += 1
            continue

        # parameter sets: cartesian product of "sweep" (values replaced by
        # --set) plus explicit "configs" (filtered by --set values)
        sweep = dict(tb.get("sweep", {}))
        for k, v in overrides.items():
            if k in sweep or not tb.get("configs"):
                sweep[k] = v
        names = list(sweep)
        param_sets = [dict(zip(names, c)) for c in itertools.product(*[sweep[n] for n in names])] \
            if sweep else []
        for c in tb.get("configs", []):
            if all(str(c.get(k)) in v for k, v in overrides.items() if k in c):
                param_sets.append(c)
        if not param_sets:
            param_sets = [{}]

        for params in param_sets:
            ptxt = ";".join(f"{k}={v}" for k, v in params.items())
            tag = "_".join(f"{k}{v}" for k, v in params.items()) or "default"
            gen = [f"-G{k}={v}" for k, v in params.items()]
            t0 = time.time()
            try:
                extra_libs = [x for l in tb.get("libs", []) for x in ("-L", l)]
                rc, out = run(["vsim", "-c", "-quiet", "-L", lib, *extra_libs, *gen, f"{lib}.{tb['top']}",
                               "-do", "run -all; quit -f"],
                              cwd=work, log=logs / f"{tb_name}_{tag}.log", timeout=args.timeout)
            except subprocess.TimeoutExpired:
                rc, out = -1, "TIMEOUT"
            dt = time.time() - t0

            m_pass, m_fail = PASS_RE.search(out), FAIL_RE.search(out)
            if m_pass and not m_fail and not ERR_RE.search(out):
                status, vec, err = "PASS", m_pass.group(1), m_pass.group(2)
            elif m_fail:
                status, vec, err = "FAIL", m_fail.group(1), m_fail.group(2)
            else:
                status, vec, err = ("TIMEOUT" if out == "TIMEOUT" else "ERROR"), "", ""
            if status != "PASS":
                n_fail += 1
            print(f"  {status:7s} {tb_name:24s} {ptxt:40s} vectors={vec:>8s} errors={err:>3s} ({dt:6.1f}s)")
            rows.append({"testbench": tb_name, "params": ptxt, "status": status,
                         "vectors": vec, "errors": err, "runtime_s": f"{dt:.1f}",
                         "timestamp": _dt.datetime.now().isoformat(timespec="seconds")})

    if rows and not args.no_csv and "results" in cfg:
        out_csv = (sim_dir / cfg["results"]).resolve()
        merge_results(out_csv, rows)
        print(f"results -> {out_csv}")

    print(f"=== {len(rows)} run(s), {n_fail} failure(s)")
    return 1 if n_fail else 0


if __name__ == "__main__":
    sys.exit(main())
