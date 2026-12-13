#!/usr/bin/env python3
"""
make_figures.py - regenerate the SVG figures of REPORT.md from ../results/.

  python multiplier/shift_and_add_core/report/make_figures.py

Standard library only (writes plain SVG with light/dark colour tokens), so the
report needs no plotting package.  Figures:
  figures/area_vs_width.svg    post-fit LEs vs operand width (W x W)
  figures/delay_vs_sta.svg     measured capture window vs Timing Analyzer corners
  figures/settling_curves.svg  fraction of failing transitions vs capture window
"""
from __future__ import annotations

import csv
import json
import math
from pathlib import Path

HERE = Path(__file__).resolve().parent
RES = HERE.parent / "results"
OUT = HERE / "figures"

# Colour roles (reference data-viz palette, slots 1-4; validated light + dark)
STYLE = """
<style>
  svg { --surface:#ffffff; --text:#191919; --text2:#666666; --grid:#e8e8e8; --axis:#bdbdbd;
        --band:#d6d6d6; --s1:#257de0; --s2:#f47230; --s3:#00b894; --s4:#f2a600; }
  @media (prefers-color-scheme: dark) {
    svg { --surface:#191919; --text:#efefef; --text2:#9c9c9c; --grid:#2e2e2e; --axis:#555555;
          --band:#474747; --s1:#338ced; --s2:#e76624; --s3:#00a888; --s4:#d28e05; }
  }
  text { font-family: system-ui, -apple-system, "Segoe UI", sans-serif; font-size: 12px; fill: var(--text); }
  .t2 { fill: var(--text2); }
  .title { font-size: 14px; font-weight: 600; }
  .grid { stroke: var(--grid); stroke-width: 1; }
  .axis { stroke: var(--axis); stroke-width: 1; }
</style>
"""

W, H = 760, 400
ML, MR, MT, MB = 70, 150, 44, 50          # margins (right margin holds direct labels)


def svg(title: str, body: list[str]) -> str:
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}" '
            f'role="img" aria-label="{title}">{STYLE}'
            f'<rect width="{W}" height="{H}" fill="var(--surface)"/>'
            f'<text class="title" x="{ML}" y="24">{title}</text>' + "".join(body) + "</svg>")


class Axes:
    def __init__(self, x0, x1, y0, y1, xlog=False, ylog=False):
        self.x0, self.x1, self.y0, self.y1, self.xlog, self.ylog = x0, x1, y0, y1, xlog, ylog

    def _n(self, v, lo, hi, log):
        if log:
            v, lo, hi = math.log10(v), math.log10(lo), math.log10(hi)
        return (v - lo) / (hi - lo)

    def x(self, v):
        return ML + self._n(v, self.x0, self.x1, self.xlog) * (W - ML - MR)

    def y(self, v):
        return H - MB - self._n(v, self.y0, self.y1, self.ylog) * (H - MT - MB)

    def frame(self, xticks, yticks, xlabel, ylabel, xfmt=str, yfmt=str) -> list[str]:
        out = []
        for t in yticks:
            yy = self.y(t)
            out.append(f'<line class="grid" x1="{ML}" x2="{W - MR}" y1="{yy:.1f}" y2="{yy:.1f}"/>')
            out.append(f'<text class="t2" x="{ML - 8}" y="{yy + 4:.1f}" text-anchor="end">{yfmt(t)}</text>')
        out.append(f'<line class="axis" x1="{ML}" x2="{W - MR}" y1="{H - MB}" y2="{H - MB}"/>')
        for t in xticks:
            xx = self.x(t)
            out.append(f'<text class="t2" x="{xx:.1f}" y="{H - MB + 18}" text-anchor="middle">{xfmt(t)}</text>')
        out.append(f'<text class="t2" x="{(ML + W - MR) / 2:.1f}" y="{H - 12}" text-anchor="middle">{xlabel}</text>')
        out.append(f'<text class="t2" transform="translate(16 {(MT + H - MB) / 2:.1f}) rotate(-90)" '
                   f'text-anchor="middle">{ylabel}</text>')
        return out


def path(points, ax, cls_color, width=2, dash=None) -> str:
    d = " ".join(f"{'M' if i == 0 else 'L'}{ax.x(x):.1f},{ax.y(y):.1f}" for i, (x, y) in enumerate(points))
    da = f' stroke-dasharray="{dash}"' if dash else ""
    return (f'<path d="{d}" fill="none" stroke="var({cls_color})" stroke-width="{width}" '
            f'stroke-linejoin="round" stroke-linecap="round"{da}/>')


# ------------------------------------------------------------------ fig 1
def fig_area() -> None:
    rows = [r for r in csv.DictReader(open(RES / "quartus_sweep.csv"))
            if r["SIGNED"] == "0" and r["ARCH"] == "1"]
    pts = []
    for r in rows:
        w = int(r["WIDTH"])
        le = int(r["le_total"] or r["map_le_estimate"])
        pts.append((w, le, r["status"] == "ok"))
    pts.sort()
    ax = Axes(6.5, 160, 80, 60000, xlog=True, ylog=True)
    body = ax.frame([8, 16, 32, 64, 128], [100, 1000, 10000], "operand width W (bits), W x W",
                    "logic elements (log scale)", yfmt=lambda v: f"{v:,}")
    # device capacity
    cap = 22320
    body.append(f'<line x1="{ML}" x2="{W - MR}" y1="{ax.y(cap):.1f}" y2="{ax.y(cap):.1f}" '
                f'stroke="var(--text2)" stroke-width="1" stroke-dasharray="6 4"/>')
    body.append(f'<text class="t2" x="{W - MR + 8}" y="{ax.y(cap) + 4:.1f}">EP4CE22: 22,320 LEs</text>')
    # model 2 W^2
    model = [(w, 2 * w * w) for w in (7, 8, 16, 32, 64, 128, 150)]
    body.append(path(model, ax, "--text2", 1, "2 3"))
    body.append(f'<text class="t2" x="{ax.x(150) + 8:.1f}" y="{ax.y(2 * 150 * 150) + 4:.1f}">model 2·W²</text>')
    # measured
    body.append(path([(w, le) for w, le, _ in pts], ax, "--s1"))
    for w, le, ok in pts:
        fill = "var(--s1)" if ok else "var(--surface)"
        body.append(f'<circle cx="{ax.x(w):.1f}" cy="{ax.y(le):.1f}" r="5" fill="{fill}" '
                    f'stroke="var(--s1)" stroke-width="2"/>')
        lab = f"{le:,}" + ("" if ok else " (synthesis est., no fit)")
        body.append(f'<text x="{ax.x(w) - 8:.1f}" y="{ax.y(le) - 10:.1f}" text-anchor="end">{lab}</text>')
    (OUT / "area_vs_width.svg").write_text(svg("Cost: post-fit logic elements vs operand width", body),
                                           encoding="utf-8")


# ------------------------------------------------------------------ fig 2
LABELS = {
    "probe_8x8_uu": "8 x 8", "probe_16x16_uu": "16 x 16", "probe_32x32_uu": "32 x 32 u",
    "probe_32x32_ss": "32 x 32 s", "probe_64x64_uu": "64 x 64", "probe_32x8_uu": "32 x 8",
    "probe_8x64_uu": "8 x 64 swap", "probe_8x64_uu_noswap": "8 x 64 no swap", "probe_128x16_uu": "128 x 16",
}


def fig_delay() -> None:
    rows = list(csv.DictReader(open(RES / "delay_results.csv")))
    n = len(rows)
    global ML
    ml_saved, ML = ML, 130
    ax = Axes(0, 120, 0, n + 0.6)       # headroom for the legend row
    body = []
    for t in range(0, 121, 20):
        xx = ax.x(t)
        body.append(f'<line class="grid" x1="{xx:.1f}" x2="{xx:.1f}" y1="{MT}" y2="{H - MB}"/>')
        body.append(f'<text class="t2" x="{xx:.1f}" y="{H - MB + 18}" text-anchor="middle">{t}</text>')
    body.append(f'<text class="t2" x="{(ML + W - MR) / 2:.1f}" y="{H - 12}" text-anchor="middle">'
                f'minimum capture window for error-free results (ns)</text>')
    for i, r in enumerate(rows):
        yc = ax.y(n - i - 0.5)
        f0, s0, s85 = (float(r[k]) for k in ("sta_fast_0c_window_ns", "sta_slow_0c_window_ns",
                                              "sta_slow_85c_window_ns"))
        m = float(r["window_core_ns"])
        body.append(f'<text x="{ML - 10}" y="{yc + 4:.1f}" text-anchor="end">{LABELS.get(r["name"], r["name"])}</text>')
        body.append(f'<rect x="{ax.x(f0):.1f}" y="{yc - 5:.1f}" width="{ax.x(s85) - ax.x(f0):.1f}" height="10" '
                    f'rx="4" fill="var(--band)"/>')
        body.append(f'<line x1="{ax.x(s0):.1f}" x2="{ax.x(s0):.1f}" y1="{yc - 7:.1f}" y2="{yc + 7:.1f}" '
                    f'stroke="var(--text2)" stroke-width="2"/>')
        body.append(f'<circle cx="{ax.x(m):.1f}" cy="{yc:.1f}" r="5.5" fill="var(--s1)" '
                    f'stroke="var(--surface)" stroke-width="2"/>')
        body.append(f'<text x="{ax.x(s85) + 8:.1f}" y="{yc + 4:.1f}" class="t2">{m:.1f} ns '
                    f'({100 * m / s85:.0f}% of slow 85 °C)</text>')
    # legend
    lx, ly = ML, 46
    body.append(f'<circle cx="{lx + 5}" cy="{ly - 4}" r="5" fill="var(--s1)"/>'
                f'<text x="{lx + 16}" y="{ly}">measured on the FPGA (room temperature)</text>')
    body.append(f'<rect x="{lx + 285}" y="{ly - 9}" width="26" height="10" rx="4" fill="var(--band)"/>'
                f'<text x="{lx + 318}" y="{ly}">STA fast 0 °C … slow 85 °C</text>')
    body.append(f'<line x1="{lx + 496}" x2="{lx + 496}" y1="{ly - 11}" y2="{ly + 1}" stroke="var(--text2)" '
                f'stroke-width="2"/><text x="{lx + 504}" y="{ly}">slow 0 °C</text>')
    (OUT / "delay_vs_sta.svg").write_text(
        svg("Measured delay vs Timing Analyzer prediction (same placement)", body), encoding="utf-8")
    ML = ml_saved


# ------------------------------------------------------------------ fig 3
def curve(name: str) -> list[tuple[float, float]]:
    d = json.load(open(RES / "delay" / f"{name}.json"))
    pts = {}
    for sec in ("coarse", "fine"):
        for k, v in d[sec].items():
            pts[float(k)] = 100.0 * v["err"] / v["n"]
    return sorted(pts.items())


def fig_settling() -> None:
    # (config, label, colour, label position (ns, %), anchor) - placed in clear space
    series = [("probe_8x64_uu", "8 x 64, swap", "--s1", (7.4, 55), "end"),
              ("probe_16x16_uu", "16 x 16", "--s2", (14.2, 14), "start"),
              ("probe_64x64_uu", "64 x 64", "--s3", (51.5, 30), "start"),
              ("probe_8x64_uu_noswap", "8 x 64, no swap", "--s4", (22.5, 30), "start")]
    ax = Axes(0, 80, 0, 100)
    body = ax.frame(list(range(0, 81, 10)), [0, 25, 50, 75, 100], "capture window after the input change (ns)",
                    "transitions not yet settled (%)", yfmt=lambda v: f"{v}%")
    for name, label, col, (lx, ly), anchor in series:
        body.append(path([(x, y) for x, y in curve(name) if x <= 80], ax, col))
    for name, label, col, (lx, ly), anchor in series:   # labels on top of all lines
        xx, yy = ax.x(lx), ax.y(ly)
        sw = xx - 18 if anchor == "start" else xx + 4
        tx = xx if anchor == "start" else xx - 2
        body.append(f'<line x1="{sw:.1f}" x2="{sw + 12:.1f}" y1="{yy - 4:.1f}" y2="{yy - 4:.1f}" '
                    f'stroke="var({col})" stroke-width="3" stroke-linecap="round"/>')
        body.append(f'<text x="{tx:.1f}" y="{yy:.1f}" text-anchor="{anchor}">{label}</text>')
    body.append(f'<text class="t2" x="{W - MR + 8}" y="{MT + 10}">plateau ≈ 90 %: some</text>'
                f'<text class="t2" x="{W - MR + 8}" y="{MT + 26}">consecutive vectors give</text>'
                f'<text class="t2" x="{W - MR + 8}" y="{MT + 42}">the same product</text>')
    (OUT / "settling_curves.svg").write_text(
        svg("Data-dependent delay: share of input transitions still settling", body), encoding="utf-8")


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    fig_area()
    fig_delay()
    fig_settling()
    print("figures ->", OUT)
