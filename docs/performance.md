# Reproducible performance evaluation

## Commands

Run these from `proj/`, including in Fish:

```sh
make performance       # Compile, verify, measure and generate the complete report
make performance-plots # Rebuild tables/charts from saved measurements, no simulations
make clean-performance # Delete generated performance results and temporary runs only
make clean-all         # Delete all generated test/performance results and builds
```

The project-local plotting environment is already installed. On another machine,
run `make performance-setup` once. It creates `.tools/performance-venv/` and installs
the pinned Matplotlib dependencies from `scripts/performance-requirements.txt`.
This needs network access but no sudo. The simulator tools remain as described
in `LOCAL_SIMULATION.md`.
The pinned plotting environment is validated with Python 3.12; the simulator's
existing Python scripts retain their previous requirements.

`make performance` rebuilds its simulation executables and reruns its experiments
every time. It does not depend on old `build/` outputs or previous milestone CSVs.
`make performance-plots` requires an existing `measurements.json`; use the full
command after deleting that file or after changing the hardware/programs.

## Files and ownership

| Location | Contents | Delete to regenerate? |
| --- | --- | --- |
| `scripts/run_performance.py` | Experiment configurations, correctness checks, raw measurement collector | No: source |
| `scripts/plot_performance.py` | Table, chart, HTML and Markdown report generation | No: source |
| `scripts/performance-requirements.txt` | Exact plotting dependency versions | No: source |
| `tb/performance_monitor.v` and `tb/performance_*.vh` | Optional simulation-only instrumentation | No: source |
| `results/performance/` | All generated deliverables: measurements, tables, charts, reports, hash manifest | Yes |
| `build/performance/` | Compiled simulations, compile logs, per-run images/traces/states, plotting cache | Yes |
| `.tools/performance-venv/` | Reusable local plotting tools | Keep for offline regeneration; recreatable with setup |

`make clean-performance` removes exactly the two generated performance directories.
It preserves RTL, programs, scripts, documentation, local tools, Git metadata and
all earlier milestone/benchmark evidence. The general `make clean` removes the
entire temporary build tree but preserves final `results/` deliverables.
`make clean-all` removes the entire `build/` and `results/` trees plus the
regression scripts' Python caches. It preserves source, documentation and
installed tools. Recreate the outputs with `make test` and
`make performance`; the plotting dependencies do not need to be reinstalled.

## Experiments

1. **Policy comparison, 24 runs:** all six mandatory benchmark families on the
   scalar baseline and A/B/C. These include both worksheet programs, the bubble
   inner pass, and plain/unroll-2/unroll-4 64-element array loops.
2. **Window/ROB study, 32 runs:** policy C with 4, 8, 16 and 32 combined window/ROB
   entries on those six programs plus ready-bypass and register-recycling stress
   programs. Physical registers remain 96, fetch depth 8, and default latencies
   unchanged. The larger fixed physical pool prevents the pool itself from
   capping a 32-entry window. This is separate from the default 64-register C model.
3. **Latency control, 18 runs:** the six mandatory families on A/B/C with all
   logical functional-unit latencies set to one. This helps distinguish the effect
   of the different default latency model from scheduling effects.

There are 74 deterministic measured runs. Every run still passes its existing
full trace and final architectural-state comparison against the golden ISA model.
Array and bubble inputs also have independent high-level algorithm expectations.
No benchmark body is recompiled differently for different policies.

## Metrics and interpretation

Cycles count active clocks through HALT completion, including startup/draining.
Committed instructions include NOP and HALT. CPI is cycles/committed, IPC its
reciprocal, and cycle speedup is scalar cycles divided by policy cycles on the
same encoded program and input. The primary comparison uses the actual baseline
and default superscalar models, whose functional-unit latencies differ. The
latency-control experiment equalizes logical latencies, but memory/control
ordering and pipeline structure still differ. These are simulated cycle ratios,
not physical clock-frequency or wall-clock performance measurements.

The optional monitor counts unit occupied clocks independently of the testbench's
existing occupancy counters. A/B/C occupied clocks must agree with those counters
and their validated logical execution intervals. Scalar integer-ALU occupancy
includes address calculation, FP occupancy is FP EX work, and LSU occupancy is a
MEM access. Scalar has no second integer ALU.

The stall tables use **cycles with no execution issue**, not overlapping pressure
events or a sum of every unused issue slot. They form an exclusive partition,
with priority:

```text
conditional-branch recovery
jump recovery
ready work blocked by a unit / memory ordering (A/B: blocked head unit)
data dependency
window / physical pool / outstanding-entry capacity
HALT drain
control barrier
frontend / other
```

In A/B, data checks use the ordered issue head. In C they inspect waiting window
entries and distinguish missing physical operands from ready operations blocked
by unit or memory-order restrictions. Multiple restrictions can coexist; the
priority is an attribution convention. A cycle that launches one instruction in
a two-wide core is underfilled, but is not counted as a full-cycle stall. Single-
and dual-issue counts are reported separately. Scalar issue is observed at EX;
superscalar issue is functional-unit launch.

Taken conditional branches are predict-not-taken misprediction events. The
monitor attributes subsequent issue-idle clocks through the first redirected
issue to recovery. This observed recovery interval is not a counterfactual
incremental penalty compared with a correctly predicted branch. Jumps have their
own recovery category; correctly predicted branch barriers remain control waits.

Independent checks require clocks to equal the core's count, issues to equal
commits on legal programs, the issue/idle partition to cover every clock, unit
occupancy to match the existing counters/reference operation counts, and the
conditional/jump event counts to agree with reconstructed reference execution.

## Generated deliverables

Open `results/performance/index.html` in a browser or preview `report.md` in VS Code.
The report includes quantitative observations, the definitions above, and charts.

- `measurements.json`: numeric measurements, all configurations, tool versions
  and SHA-256 fingerprints of source files used for reproducibility.
- `tables/`: CSV and readable Markdown versions of the policy comparison,
  utilization, stall attribution, window sweep, latency control and full dataset.
- `charts/`: eight charts, each in PNG and vector SVG formats.
- `manifest.json`: SHA-256 checksums of the generated files.

The plotting backend is headless and writes its font cache inside
`build/performance/`. Fixed SVG IDs and omitted dates make rerendering the same
measurements reproducible. Existing milestone output directories are unaffected.
