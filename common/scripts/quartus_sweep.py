#!/usr/bin/env python3
"""
quartus_sweep.py - compile a Quartus project for every parameter combination
and collect cost (LEs, registers, DSP, memory) and timing (Fmax, critical
path) metrics into a CSV.

Each Quartus project has ``scripts/sweep.json``:

    {
      "revision": "shift_and_add_core",
      "results":  "results/quartus_sweep.csv",
      "sweep":    {"WIDTH": [8, 16, 32], "SIGNED": [0, 1], "ARCH": [0, 1]}
    }

Per configuration this runs (serially):
  quartus_sh  -t common/scripts/quartus_compile_one.tcl  (map, fit, sta, reports)
  quartus_sta -t common/scripts/sta_metrics.tcl          (critical path details)
and keeps the small text summaries in results/reports/<revision>/<config>/.

Examples (repository root):
  python common/scripts/quartus_sweep.py multiplier/shift_and_add_core
  python common/scripts/quartus_sweep.py multiplier/shift_and_add_core --set WIDTH=8 --set ARCH=1
  python common/scripts/quartus_sweep.py multiplier/shift_and_add_core --config scripts/sweep_mixed.json

A sweep file may also hold "configs": [{"WA": 8, "WB": 128, ...}, ...] - explicit
parameter sets added to the cartesian product of "sweep".

--fast-sta (or "fast_sta": true in the sweep file) skips the default Timing
Analyzer flow and takes fmax_slow_85c_mhz / fmax_slow_0c_mhz from
sta_metrics.tcl instead. The default flow's reports enumerate failing paths,
which explodes for very long combinational chains (128-bit combinational
divider: 40+ min, >30 GB RAM); the scripted analysis takes seconds and gave
identical Fmax for all 278 previously compared configurations.
"""
from __future__ import annotations

import argparse
import csv
import datetime as _dt
import itertools
import json
import shutil
import subprocess
import sys
import time
from pathlib import Path

from eda_env import quartus_exe

SCRIPTS = Path(__file__).resolve().parent

# Column order of the CSV (parameter columns are inserted after 'revision')
METRIC_COLS = [
    "status", "le_total", "le_comb_only", "le_comb_reg", "le_reg_only",
    "le_arith_mode", "le_normal_mode",
    "registers", "dsp9", "mem_bits", "virtual_pins",
    "map_le_estimate", "map_comb_functions", "map_registers", "map_dsp9",
    "fmax_slow_85c_mhz", "fmax_slow_0c_mhz",
    "sta_slow_85c_fmax_mhz", "sta_slow_85c_data_delay_ns", "sta_slow_85c_logic_levels",
    "sta_slow_0c_fmax_mhz", "sta_fast_0c_fmax_mhz", "sta_fast_0c_data_delay_ns",
    "sta_slow_85c_hold_slack_ns", "sta_fast_0c_hold_slack_ns", "worst_slack_ns",
    "probe_core_slow_85c_window_ns", "probe_core_slow_0c_window_ns", "probe_core_fast_0c_window_ns",
    "probe_ref_slow_85c_window_ns", "probe_ref_slow_0c_window_ns", "probe_ref_fast_0c_window_ns",
    "time_map_s", "time_fit_s", "time_sta_s", "time_asm_s", "timestamp",
]


def read_metrics(path: Path) -> dict[str, str]:
    out: dict[str, str] = {}
    if path.exists():
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if "=" in line:
                k, v = line.split("=", 1)
                out[k.strip()] = v.strip()
    return out


def merge_csv(csv_path: Path, rows: list[dict], param_names: list[str]) -> None:
    existing: list[dict] = []
    if csv_path.exists():
        with csv_path.open(newline="", encoding="utf-8") as f:
            existing = list(csv.DictReader(f))
    key = lambda r: (r.get("revision", ""), r.get("config", ""))
    merged = {key(r): r for r in existing}
    for r in rows:
        merged[key(r)] = r
    pnames = list(dict.fromkeys(param_names + [c for r in existing for c in r
                                               if c not in METRIC_COLS and c not in ("revision", "config")]))
    fields = ["revision", "config", *pnames, *METRIC_COLS]

    def sort_key(r):
        return (r.get("revision", ""), *[_num(r.get(p, "")) for p in pnames])

    csv_path.parent.mkdir(parents=True, exist_ok=True)
    with csv_path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=fields, extrasaction="ignore")
        w.writeheader()
        for r in sorted(merged.values(), key=sort_key):
            w.writerow(r)


def _num(s: str):
    try:
        return (0, float(s))
    except ValueError:
        return (1, s)


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("project_dir", type=Path)
    ap.add_argument("--revision", help="override sweep.json revision")
    ap.add_argument("--set", action="append", default=[], metavar="NAME=V1,V2")
    ap.add_argument("--config", default="scripts/sweep.json",
                    help="sweep description, relative to the project (default scripts/sweep.json)")
    ap.add_argument("--dry-run", action="store_true", help="list the configurations only")
    ap.add_argument("--fast-sta", action="store_true",
                    help="skip the default Timing Analyzer flow; Fmax from sta_metrics.tcl")
    args = ap.parse_args()

    pdir = args.project_dir.resolve()
    cfg = json.loads((pdir / args.config).read_text(encoding="utf-8"))
    qpf = next(pdir.glob("*.qpf"))
    project = qpf.stem
    rev = args.revision or cfg.get("revision", project)
    fast_sta = args.fast_sta or bool(cfg.get("fast_sta", False))
    overrides = {}
    for it in args.set:
        k, v = it.split("=", 1)
        overrides[k] = [x for x in v.split(",") if x]

    # parameter sets = cartesian product of "sweep" (values replaced by --set)
    #                + explicit "configs" list (filtered by --set values)
    sweep = {k: [str(x) for x in v] for k, v in cfg.get("sweep", {}).items()}
    for k, v in overrides.items():
        if k in sweep or not cfg.get("configs"):
            sweep[k] = v
    param_sets = [dict(zip(sweep, c)) for c in itertools.product(*sweep.values())] if sweep else []
    for c in cfg.get("configs", []):
        c = {k: str(v) for k, v in c.items()}
        if all(c.get(k) in v for k, v in overrides.items() if k in c) and c not in param_sets:
            param_sets.append(c)
    names = list(dict.fromkeys(k for ps in param_sets for k in ps))
    csv_path = pdir / cfg.get("results", "results/quartus_sweep.csv")
    if args.dry_run:
        for ps in param_sets:
            print(";".join(f"{k}={v}" for k, v in ps.items()))
        print(f"{len(param_sets)} configuration(s) for revision {rev}")
        return 0

    q_sh, q_sta = quartus_exe("quartus_sh"), quartus_exe("quartus_sta")
    n_fail = 0
    for params in param_sets:
        config = ";".join(f"{k}={v}" for k, v in params.items())
        tag = "_".join(f"{k}{v}" for k, v in params.items())
        rdir = pdir / "results" / "reports" / rev / tag
        rdir.mkdir(parents=True, exist_ok=True)
        mfile = rdir / "metrics.txt"
        mfile.unlink(missing_ok=True)

        t0 = time.time()
        print(f"--- {rev}: {config}", flush=True)
        kv = [f"{k}={v}" for k, v in params.items()]
        p = subprocess.run([q_sh, "-t", str(SCRIPTS / "quartus_compile_one.tcl"),
                            str(pdir), project, rev, str(mfile), *kv,
                            *(["+nosta"] if fast_sta else [])],
                           capture_output=True, text=True)
        (rdir / "compile.log").write_text(p.stdout + p.stderr, encoding="utf-8")
        m = read_metrics(mfile)
        if m.get("status") == "ok":
            p2 = subprocess.run([q_sta, "-t", str(SCRIPTS / "sta_metrics.tcl"),
                                 str(pdir), project, rev, str(mfile)],
                                capture_output=True, text=True)
            (rdir / "sta_metrics.log").write_text(p2.stdout + p2.stderr, encoding="utf-8")
            m = read_metrics(mfile)
            if fast_sta:     # Fmax summary columns from the scripted analysis
                for c in ("85c", "0c"):
                    if f"sta_slow_{c}_fmax_mhz" in m:
                        m.setdefault(f"fmax_slow_{c}_mhz", m[f"sta_slow_{c}_fmax_mhz"])
        if not m:
            m = {"status": "script_error"}
        if m.get("status") != "ok":
            n_fail += 1

        # keep the human-readable summaries (renamed: *.summary is gitignored)
        summaries = [(".map.summary", "map_summary.txt"), (".fit.summary", "fit_summary.txt")]
        if fast_sta:     # no default timing run: a .sta.summary would be stale
            (rdir / "sta_summary.txt").unlink(missing_ok=True)
        else:
            summaries.append((".sta.summary", "sta_summary.txt"))
        for ext, dst in summaries:
            src = pdir / "output_files" / f"{rev}{ext}"
            if src.exists():
                shutil.copyfile(src, rdir / dst)

        row = {"revision": rev, "config": config, **params, **m,
               "timestamp": _dt.datetime.now().isoformat(timespec="seconds")}
        merge_csv(csv_path, [row], names)
        print(f"    status={m.get('status')} LEs={m.get('le_total', m.get('map_le_estimate', '?'))} "
              f"regs={m.get('registers', '?')} dsp9={m.get('dsp9', '?')} "
              f"fmax(slow85)={m.get('sta_slow_85c_fmax_mhz', m.get('fmax_slow_85c_mhz', '?'))} MHz "
              f"({time.time() - t0:.0f}s)", flush=True)

    print(f"results -> {csv_path}  ({n_fail} non-ok configuration(s))")
    return 0


if __name__ == "__main__":
    sys.exit(main())
