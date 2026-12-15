#!/usr/bin/env python3
"""Draw a waveform figure for the README from a real simulation dump.

    python3 scripts/plot_waves.py tb_soc.vcd docs/img/pipeline_hazards_waveform.png

Reads the VCD written by `vvp ... +vcd` for the pipeline_hazards program and draws
cycles 55-68: a load-use stall, two taken branches with flushed instructions and
operand forwarding.
"""
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

T = 20000          # clock period in ps (tb_soc.v: 50 MHz)
FIRST, LAST = 55, 68

P = "tb_soc.dut.u_core."
SIGNALS = [  # (label, vcd name, kind)
    ("clk",          "tb_soc.clk",        "clk"),
    ("ID: pc_d",     P + "pc_d[31:0]",    "bus"),
    ("ID: instr_d",  P + "instr_d[31:0]", "bus"),
    ("ID: valid_d",  P + "valid_d",       "bit"),
    ("stall_d",      P + "stall_d",       "bit"),
    ("redirect_e",   P + "redirect_e",    "bit"),
    ("fwd_a_m",      P + "fwd_a_m",       "bit"),
    ("fwd_a_w",      P + "fwd_a_w",       "bit"),
    ("fwd_b_m",      P + "fwd_b_m",       "bit"),
    ("fwd_b_w",      P + "fwd_b_w",       "bit"),
    ("EX: pc_e",     P + "pc_e[31:0]",    "bus"),
    ("EX: valid_e",  P + "valid_e",       "bit"),
]

def read_vcd(path, wanted):
    ids, scope, data, t, defs = {}, [], {}, 0, True
    with open(path) as f:
        for line in f:
            tok = line.split()
            if not tok:
                continue
            if defs:
                if tok[0] == "$scope":
                    scope.append(tok[2])
                elif tok[0] == "$upscope":
                    scope.pop()
                elif tok[0] == "$var":
                    rng = tok[5] if len(tok) > 6 and tok[5].startswith("[") else ""
                    name = ".".join(scope + [tok[4]]) + rng
                    if name in wanted:
                        ids.setdefault(tok[3], []).append(name)
                        data[name] = []
                elif tok[0] == "$enddefinitions":
                    defs = False
                continue
            c = tok[0][0]
            if c == "#":
                t = int(tok[0][1:])
            elif c in "bB" and len(tok) >= 2 and tok[1] in ids:
                for n in ids[tok[1]]:
                    data[n].append((t, tok[0][1:]))
            elif c in "01xXzZ" and tok[0][1:] in ids:
                for n in ids[tok[0][1:]]:
                    data[n].append((t, c))
    return data

def value_at(changes, t):
    v = "x"
    for tt, val in changes:
        if tt > t:
            break
        v = val
    return v

def main(vcd_path, out_path):
    data = read_vcd(vcd_path, {s[1] for s in SIGNALS})
    cycles = list(range(FIRST, LAST + 1))
    sample = lambda name, c: value_at(data[name], c * T + 15000)  # mid-cycle

    fig, ax = plt.subplots(figsize=(15, 7.2), dpi=150)
    row_h, n = 1.0, len(SIGNALS)
    x0 = FIRST

    # highlight the interesting cycles
    marks = {59: ("load-use\nstall", "#f6c26b"), 61: ("branch taken\n(redirect)", "#f19c99"),
             65: ("branch taken\n(redirect)", "#f19c99")}
    for c, (txt, col) in marks.items():
        ax.axvspan(c, c + 1, color=col, alpha=0.35, lw=0)
        ax.text(c + 0.5, n + 0.15, txt, ha="center", va="bottom", fontsize=8.5)

    for i, (label, name, kind) in enumerate(SIGNALS):
        y = n - 1 - i
        ax.text(x0 - 0.15, y + 0.4, label, ha="right", va="center", fontsize=9.5, family="monospace")
        if kind == "clk":
            xs, ys = [], []
            for c in cycles:
                xs += [c, c, c + 0.5, c + 0.5]
                ys += [y + 0.1, y + 0.75, y + 0.75, y + 0.1]
            xs.append(LAST + 1); ys.append(y + 0.1)
            ax.plot(xs, ys, color="#333", lw=1)
        elif kind == "bit":
            xs, ys = [], []
            for c in cycles:
                v = sample(name, c)
                lvl = y + (0.75 if v == "1" else 0.1)
                xs += [c, c + 1]
                ys += [lvl, lvl]
            ax.plot(xs, ys, color="#1f6fb2", lw=1.6, drawstyle="default")
        else:  # bus
            prev = None
            for c in cycles:
                v = sample(name, c)
                try:
                    val = int(v, 2)
                except ValueError:
                    val = None
                lo, hi = y + 0.1, y + 0.75
                if v != prev:  # transition: draw an X shape
                    ax.plot([c - 0.06, c + 0.06], [lo, hi], color="#2a7a3b", lw=1)
                    ax.plot([c - 0.06, c + 0.06], [hi, lo], color="#2a7a3b", lw=1)
                start = c + 0.06 if v != prev else c - 0.06   # no gap when the value holds
                ax.plot([start, c + 0.94], [lo, lo], color="#2a7a3b", lw=1)
                ax.plot([start, c + 0.94], [hi, hi], color="#2a7a3b", lw=1)
                if v != prev:
                    txt = ("%x" % val) if val is not None else "x"
                    if "instr" in label:
                        txt = "%08x" % val if val is not None else "x"
                    ax.text(c + 0.5, y + 0.42, txt, ha="center", va="center", fontsize=7.5, family="monospace")
                prev = v
            ax.plot([LAST + 1 - 0.06, LAST + 1], [y + 0.1, y + 0.1], color="#2a7a3b", lw=1)
            ax.plot([LAST + 1 - 0.06, LAST + 1], [y + 0.75, y + 0.75], color="#2a7a3b", lw=1)

    for c in cycles + [LAST + 1]:
        ax.axvline(c, color="#ddd", lw=0.6, zorder=0)
    for c in cycles:
        ax.text(c + 0.5, -0.35, str(c), ha="center", va="center", fontsize=8, color="#666")
    ax.text(x0 - 0.15, -0.35, "cycle", ha="right", va="center", fontsize=8.5, color="#666")

    ax.set_xlim(x0 - 2.3, LAST + 1.1)
    ax.set_ylim(-0.7, n + 0.9)
    ax.axis("off")
    ax.set_title("Pipeline hazard test, cycles %d-%d (Icarus Verilog simulation of rtl/)" % (FIRST, LAST),
                 fontsize=11, loc="left")
    fig.tight_layout()
    fig.savefig(out_path)

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
