#!/usr/bin/env python3
"""Create reproducible CSV/Markdown tables, PNG/SVG charts and report pages."""
import csv
import hashlib
import html
import json
import os
from pathlib import Path

# Keep font caches inside removable build output and use a headless renderer.
ROOT = Path(__file__).resolve().parents[1]
os.environ.setdefault("MPLCONFIGDIR", str(ROOT/"build/performance/matplotlib"))
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np

ORDER = ("worksheet_dependencies", "worksheet_unrenamed", "bubble_sort_inner",
         "array64", "array64_unroll2", "array64_unroll4")
LABELS = dict(worksheet_dependencies="Dependency\nworksheet", worksheet_unrenamed="Renaming\nworksheet",
              bubble_sort_inner="Bubble-sort\ninner pass", array64="Array\nplain",
              array64_unroll2="Array\nunroll 2", array64_unroll4="Array\nunroll 4",
              ready_bypass="Ready bypass", reclaim="Register recycling")
MODELS = ("scalar", "A", "B", "C")
COLORS = dict(scalar="#718096", A="#2878b5", B="#159782", C="#d78026")
IDLE = ("idle_data_cycles", "idle_unit_resource_cycles", "idle_capacity_cycles",
        "idle_conditional_recovery_cycles", "idle_jump_recovery_cycles",
        "idle_control_cycles", "idle_drain_cycles", "idle_frontend_cycles")
IDLE_LABELS = ("Data", "Unit / memory order", "Capacity", "Conditional recovery",
               "Jump recovery", "Control barrier", "Drain", "Frontend / other")
UNITS = ("int0", "int1", "fp", "lsu")


def display(value):
    return format(value, ".9g") if isinstance(value, float) else str(value)


def markdown_table(rows, columns):
    lines = ["| " + " | ".join(columns) + " |", "| " + " | ".join("---" for _ in columns) + " |"]
    for row in rows:
        lines.append("| " + " | ".join(display(row.get(key, "")) for key in columns) + " |")
    return "\n".join(lines)


def html_table(rows, columns):
    return ("<div class='table-wrap'><table><thead><tr>" +
            "".join("<th>"+html.escape(key)+"</th>" for key in columns) + "</tr></thead><tbody>" +
            "".join("<tr>"+"".join("<td>"+html.escape(display(row.get(key,"")))+"</td>" for key in columns)+"</tr>" for row in rows) +
            "</tbody></table></div>")


def write_table(directory, name, rows, columns):
    with (directory/(name+".csv")).open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=columns, extrasaction="ignore", lineterminator="\n")
        writer.writeheader()
        writer.writerows({key:display(row.get(key,"")) for key in columns} for row in rows)
    (directory/(name+".md")).write_text(markdown_table(rows, columns)+"\n")


def save(fig, charts, name):
    fig.savefig(charts/(name+".png"), dpi=180, bbox_inches="tight", facecolor="white",
                metadata={"Software":"ECE447 reproducible performance workflow"})
    fig.savefig(charts/(name+".svg"), bbox_inches="tight", facecolor="white",
                metadata={"Date":None, "Creator":"ECE447 reproducible performance workflow"})
    plt.close(fig)


def charts_for(rows, directory):
    plt.rcParams.update({"font.family":"DejaVu Sans", "font.size":10, "axes.spines.top":False,
                         "axes.spines.right":False, "axes.titleweight":"bold", "axes.grid":True,
                         "axes.axisbelow":True, "grid.alpha":0.18, "svg.fonttype":"none",
                         "svg.hashsalt":"ece447-performance"})
    main = [r for r in rows if r["experiment"] == "policy_comparison"]
    lookup = {(r["benchmark"],r["policy"]):r for r in main}
    fig, axes = plt.subplots(2,3,figsize=(13,7.5),layout="constrained")
    for benchmark, ax in zip(ORDER, axes.flat):
        values = [lookup[benchmark,p]["cycles"] for p in MODELS]
        bars = ax.bar(MODELS,values,color=[COLORS[p] for p in MODELS],width=.65)
        ax.bar_label(bars,padding=4,fontsize=10)
        ax.set(title=LABELS[benchmark].replace("\n"," "),ylabel="Clock cycles",ylim=(0,max(values)*1.22))
    fig.suptitle("Execution cycles on the implemented models\nEach panel has its own vertical scale",fontsize=15)
    save(fig,directory,"cycles")
    x=np.arange(len(ORDER)); width=.21
    for metric,title,ylabel,models,filename in [
        ("ipc","Instructions completed per clock cycle","IPC",MODELS,"ipc"),
        ("speedup_over_scalar","Cycle speedup relative to the scalar baseline","Scalar cycles / model cycles",("A","B","C"),"speedup")]:
        fig,ax=plt.subplots(figsize=(12,5),layout="constrained")
        for index,p in enumerate(models):
            values=[lookup[b,p][metric] for b in ORDER]
            bars=ax.bar(x+(index-(len(models)-1)/2)*width,values,width,label=p,color=COLORS[p])
            ax.bar_label(bars,fmt="%.2f",fontsize=8,padding=3)
        if metric.startswith("speedup"): ax.axhline(1,color="#333333",linestyle="--",linewidth=1)
        ax.set_xticks(x,[LABELS[b] for b in ORDER]); ax.set(ylabel=ylabel,title=title)
        ax.set_ylim(0,max(lookup[b,p][metric] for b in ORDER for p in models)*1.2)
        ax.legend(ncol=len(models),frameon=False)
        save(fig,directory,filename)
    ordered=[lookup[b,p] for b in ORDER for p in MODELS]
    matrix=np.array([[r[u+"_utilization"] for u in UNITS] for r in ordered])
    fig,ax=plt.subplots(figsize=(9,11),layout="constrained")
    image=ax.imshow(matrix,cmap="Blues",vmin=0,vmax=1,aspect="auto")
    ax.grid(False); ax.set_xticks(range(4),["Integer 0","Integer 1","Floating point","Load/store"])
    ax.set_yticks(range(len(ordered)),[LABELS[r["benchmark"]].replace("\n"," ")+" / "+r["policy"] for r in ordered])
    for y,row in enumerate(ordered):
        for col,u in enumerate(UNITS):
            value=row[u+"_utilization"]
            text="n/a" if row["policy"]=="scalar" and u=="int1" else f"{value:.0%}"
            ax.text(col,y,text,ha="center",va="center",color="white" if value>.55 else "#17212b",fontsize=9)
    ax.set_title("Functional-unit occupancy / total cycles")
    fig.colorbar(image,ax=ax,shrink=.6,label="Utilization")
    save(fig,directory,"unit_utilization")
    fig,ax=plt.subplots(figsize=(13,11),layout="constrained")
    left=np.zeros(len(ordered)); palette=plt.get_cmap("tab20")
    for index,(key,label) in enumerate(zip(IDLE,IDLE_LABELS)):
        values=np.array([r[key] for r in ordered])
        ax.barh(range(len(ordered)),values,left=left,label=label,color=palette(index*2))
        left+=values
    ax.set_yticks(range(len(ordered)),[LABELS[r["benchmark"]].replace("\n"," ")+" / "+r["policy"] for r in ordered])
    ax.invert_yaxis(); ax.set(xlabel="Cycles with no execution issue",title="Observed issue-idle cycles by primary reason")
    ax.legend(ncol=4,loc="upper center",bbox_to_anchor=(.5,-.06),fontsize=9,frameon=False)
    save(fig,directory,"idle_breakdown")
    sweep=[r for r in rows if r["experiment"]=="rob_sweep"]
    fig,axes=plt.subplots(2,4,figsize=(16,7),layout="constrained")
    for benchmark,ax in zip((*ORDER,"ready_bypass","reclaim"),axes.flat):
        points=sorted((r for r in sweep if r["benchmark"]==benchmark),key=lambda r:r["rob_size"])
        xs=[r["rob_size"] for r in points]; ys=[r["cycles"] for r in points]
        ax.plot(xs,ys,"o-",color=COLORS["C"],linewidth=2)
        for size,value in zip(xs,ys): ax.annotate(str(value),(size,value),xytext=(0,8),textcoords="offset points",ha="center",fontsize=9)
        ax.set_xticks(xs); ax.set(title=LABELS[benchmark].replace("\n"," "),xlabel="Window / ROB entries",ylabel="Clock cycles")
        ax.margins(y=.3)
    fig.suptitle("Policy C window-size study\nPhysical registers = 96, fetch queue = 8, unit latencies fixed",fontsize=15)
    save(fig,directory,"rob_sweep")
    uniform={(r["benchmark"],r["policy"]):r for r in rows if r["experiment"]=="latency_control"}
    fig,axes=plt.subplots(1,3,figsize=(16,5.5),layout="constrained")
    for policy,ax in zip(("A","B","C"),axes):
        for offset,label,source,alpha in [(-.18,"Default latencies",lookup,.95),(.18,"All latencies = 1",uniform,.45)]:
            ax.bar(x+offset,[source[b,policy]["speedup_over_scalar"] for b in ORDER],.34,label=label,color=COLORS[policy],alpha=alpha)
        ax.axhline(1,color="#444444",linestyle="--",linewidth=1)
        ax.set_xticks(x,[LABELS[b] for b in ORDER],rotation=35,ha="right",fontsize=8)
        ax.set(title="Policy "+policy,ylabel="Cycle speedup over scalar")
        ax.legend(fontsize=8,frameon=False)
    fig.suptitle("Latency control experiment\nEqual logical latencies do not equalize memory/control ordering or pipeline structure",fontsize=14)
    save(fig,directory,"latency_control")
    fig,ax=plt.subplots(figsize=(10,5),layout="constrained")
    versions=("array64","array64_unroll2","array64_unroll4"); positions=np.arange(3)
    for index,policy in enumerate(MODELS):
        bars=ax.bar(positions+(index-1.5)*.19,[lookup[b,policy]["cycles"] for b in versions],.19,label=policy,color=COLORS[policy])
        ax.bar_label(bars,padding=3,fontsize=9)
    ax.set_xticks(positions,["Plain (64 iterations)","Unroll 2 (32 iterations)","Unroll 4 (16 iterations)"])
    ax.set(ylabel="Clock cycles",title="Loop unrolling on identical 64-element input")
    ax.legend(ncol=4,frameon=False); ax.margins(y=.15)
    save(fig,directory,"unrolling")


def generate(output):
    payload=json.loads((output/"measurements.json").read_text())
    rows=payload["measurements"]
    assert payload["correctness_checked"] and payload["simulation_runs"]==len(rows)==74
    tables,charts=output/"tables",output/"charts"
    tables.mkdir(parents=True,exist_ok=True); charts.mkdir(parents=True,exist_ok=True)
    main=[r for r in rows if r["experiment"]=="policy_comparison"]
    sweep=[r for r in rows if r["experiment"]=="rob_sweep"]
    uniform=[r for r in rows if r["experiment"]=="latency_control"]
    primary=["benchmark","policy","cycles","committed","cpi","ipc","scalar_cycles","speedup_over_scalar"]
    utilization=["benchmark","policy",*[u+suffix for u in UNITS for suffix in ("_busy_cycles","_utilization")]]
    stalls=["benchmark","policy","cycles","issue_cycles",*IDLE,"branch_mispredictions","jump_redirects"]
    write_table(tables,"policy_comparison",main,primary)
    write_table(tables,"unit_utilization",main,utilization)
    write_table(tables,"stall_breakdown",main,stalls)
    write_table(tables,"rob_sweep",sweep,["benchmark","rob_size","phys_regs","queue_depth","cycles","committed","cpi","ipc","speedup_over_rob4"])
    write_table(tables,"latency_control",uniform,["benchmark","policy","cycles","committed","cpi","ipc","speedup_over_scalar"])
    write_table(tables,"all_measurements",rows,list(rows[0]))
    charts_for(rows,charts)
    lookup={(r["benchmark"],r["policy"]):r for r in main}
    notes=[]
    for policy in MODELS:
        plain=lookup["array64",policy]["cycles"]; two=lookup["array64_unroll2",policy]["cycles"]; four=lookup["array64_unroll4",policy]["cycles"]
        notes.append(f"{policy}: array loop cycles are {plain} plain, {two} with unroll 2 and {four} with unroll 4 ({plain/four:.3f}x plain/unroll-4 cycle ratio).")
    for name in (*ORDER,"ready_bypass","reclaim"):
        points=sorted((r for r in sweep if r["benchmark"]==name),key=lambda r:r["rob_size"])
        notes.append(f"C window study, {name}: {points[0]['cycles']} cycles at 4 entries and {points[-1]['cycles']} at 32 entries ({points[0]['cycles']/points[-1]['cycles']:.3f}x ratio).")
    saturated=[]
    for name in (*ORDER,"ready_bypass","reclaim"):
        points=[r for r in sweep if r["benchmark"]==name]
        if all(r["cycles"]==min(p["cycles"] for p in points) for r in points if r["rob_size"]>=8):
            saturated.append(name)
    notes.append(f"{len(saturated)} of the 8 sweep workloads reach their best measured cycle count by an 8-entry window; increasing to 16/32 does not improve those cases. This is a result for these workloads and this conservative memory/control design, not a general limit of out-of-order processors.")
    notes.append("Unrolling performs the same 64 additions and memory updates with 387, 291 and 243 dynamic instructions (including setup/HALT). It reduces loop-control work and redirects, while the single ordered LSU still limits memory parallelism. A lower instruction count can reduce execution cycles even when IPC itself falls.")
    array_c=lookup["array64","C"]
    notes.append(f"For the plain array under C, {array_c['idle_control_cycles']} issue-idle cycles are attributed to control barriers and {array_c['idle_unit_resource_cycles']} to unit/memory-order restrictions. A larger window alone cannot remove the implementation's branch barriers or ordered-memory rule.")
    explanation=(
        "All 74 measured runs passed the existing full instruction-trace, architectural-register and data-memory checks. "
        "The new array and bubble programs additionally use independent high-level algorithm expectations. "
        "Each policy uses the same encoded program and initial memory for a benchmark. Cycles include startup and draining; NOP and HALT count as completed instructions.")
    caveats=[
        "Primary comparisons measure the actual implemented models. Scalar operations occupy one EX/MEM stage, while default A/B/C logical latencies are integer 1, MUL 3, FADD 3, FMUL 5 and LSU 2. Speedup therefore includes timing-model changes as well as issue width.",
        "The latency-control experiment sets all A/B/C logical unit latencies to one. It controls this timing difference; scalar versus superscalar memory serialization, control barriers and pipeline structures still differ.",
        "The window study varies only C's combined window/ROB size (4, 8, 16, 32). Physical registers stay at 96, fetch depth at 8, and default unit latencies stay fixed. The primary C model has 64 physical registers; do not substitute its row for the sweep's 16-entry point.",
        "Idle breakdowns partition cycles with no execution issue, using this priority: conditional recovery, jump recovery, unit/memory-order resource, data, capacity, drain, control, frontend/other. Different causes can coexist; this is a declared attribution convention, not a unique causal proof or an additive CPI model. Cycles issuing one of two possible instructions are reported separately and are not classified as full-cycle stalls.",
        "Conditional branches predict not taken. A taken BEQ/BGEZ is counted as a misprediction. Recovery idle cycles run from its redirect until the first instruction issues on the redirected path. This is observed recovery time, not a counterfactual incremental penalty. Jumps are counted separately. Control barriers also stall correctly predicted branches; those waits are not labeled mispredictions.",
        "Scalar issue is observed at EX; A/B/C issue is the functional-unit launch. Scalar integer utilization includes load/store address computation, and its LSU occupancy is the MEM access. A/B/C utilization uses logical unit reservations, including launch. No integer-1 unit exists in scalar.",
        "Arithmetic is combinational with countdown latency wrappers in the superscalar cores. These are deterministic simulated cycle measurements, not hardware clock-frequency or wall-clock speedup claims. FP uses the documented simplified binary32 subset.",
    ]
    sections=[("Execution cycles","cycles"),("IPC","ipc"),("Cycle speedup","speedup"),
              ("Functional-unit utilization","unit_utilization"),("Issue-idle breakdown","idle_breakdown"),
              ("Window-size study","rob_sweep"),("Latency control","latency_control"),("Loop unrolling","unrolling")]
    lines=["# Performance comparison and parameter study","",explanation,"", "## Reproduce or remove","",
           "```sh","make performance       # Compile, verify, measure, generate tables and charts",
           "make performance-plots # Rebuild tables/charts from measurements.json; no simulation",
           "make clean-performance # Delete only results/performance and build/performance","```","",
           "One-time plotting setup on another machine: `make performance-setup`. No sudo is needed.","",
           "## Policy comparison","",markdown_table(main,primary),"", "## Observations","",
           *["- "+note for note in notes],"", "## Interpretation and metric definitions","",*["- "+note for note in caveats],""]
    for title,name in sections: lines += ["## "+title,"",f"![{title}](charts/{name}.png)","",f"[Vector SVG](charts/{name}.svg)",""]
    lines += ["## Data and verification","", "CSV and readable Markdown tables are in `tables/`. Raw measurements, configurations and source SHA-256 hashes are in `measurements.json`. "
              "All simulation traces and compiler logs are under `build/performance/`. The source scripts and testbench instrumentation remain outside these generated directories.",""]
    (output/"report.md").write_text("\n".join(lines))
    page=["<!doctype html><html lang='en'><meta charset='utf-8'><title>ECE447 Performance</title>",
          "<style>body{font:16px/1.55 system-ui,sans-serif;max-width:1200px;margin:40px auto;padding:0 24px;color:#17212b}h1,h2{line-height:1.2}.table-wrap{overflow:auto}table{border-collapse:collapse;font-size:13px;width:100%}td,th{padding:8px;border-bottom:1px solid #dde4eb;text-align:right;white-space:nowrap}th{background:#edf2f7}td:first-child,th:first-child{text-align:left}img{max-width:100%;height:auto}code,pre{background:#f3f5f7;padding:3px 6px}li{margin:.6em 0}a{color:#1765a8}</style>",
          "<h1>Performance comparison and parameter study</h1><p>"+html.escape(explanation)+"</p>",
          "<p><code>make performance</code> regenerates everything. <code>make performance-plots</code> redraws saved measurements. <code>make clean-performance</code> removes generated performance files.</p>",
          "<h2>Policy comparison</h2>",html_table(main,primary),"<h2>Observations</h2><ul>",
          *["<li>"+html.escape(note)+"</li>" for note in notes],"</ul><h2>Interpretation and metric definitions</h2><ul>",
          *["<li>"+html.escape(note)+"</li>" for note in caveats],"</ul>"]
    for title,name in sections:
        page += ["<h2>"+html.escape(title)+"</h2>",f"<img src='charts/{name}.png' alt='{html.escape(title)}' loading='lazy'>",
                 f"<p><a href='charts/{name}.svg'>Vector SVG</a></p>"]
    page += ["<h2>Tables</h2><ul>"]
    for name in ("policy_comparison","unit_utilization","stall_breakdown","rob_sweep","latency_control","all_measurements"):
        page.append(f"<li><a href='tables/{name}.csv'>{name}: CSV</a> / <a href='tables/{name}.md'>Markdown</a></li>")
    page += ["</ul><p><a href='measurements.json'>Raw verified measurements and source hashes</a></p></html>"]
    (output/"index.html").write_text("\n".join(page)+"\n")
    files={str(p.relative_to(output)):hashlib.sha256(p.read_bytes()).hexdigest()
           for p in sorted(output.rglob('*')) if p.is_file() and p.name != "manifest.json"}
    (output/"manifest.json").write_text(json.dumps(dict(simulation_runs=74,generated_files_sha256=files),indent=2,sort_keys=True)+"\n")
    print(f"Generated {len(files)} files plus manifest in {output}",flush=True)
