# Performance comparison and parameter study

All 74 measured runs passed the existing full instruction-trace, architectural-register and data-memory checks. The new array and bubble programs additionally use independent high-level algorithm expectations. Each policy uses the same encoded program and initial memory for a benchmark. Cycles include startup and draining; NOP and HALT count as completed instructions.

## Reproduce or remove

```sh
make performance       # Compile, verify, measure, generate tables and charts
make performance-plots # Rebuild tables/charts from measurements.json; no simulation
make clean-performance # Delete only results/performance and build/performance
```

One-time plotting setup on another machine: `make performance-setup`. No sudo is needed.

## Policy comparison

| benchmark | policy | cycles | committed | cpi | ipc | scalar_cycles | speedup_over_scalar |
| --- | --- | --- | --- | --- | --- | --- | --- |
| worksheet_dependencies | scalar | 26 | 22 | 1.18181818 | 0.846153846 | 26 | 1 |
| worksheet_unrenamed | scalar | 19 | 15 | 1.26666667 | 0.789473684 | 19 | 1 |
| bubble_sort_inner | scalar | 160 | 126 | 1.26984127 | 0.7875 | 160 | 1 |
| array64 | scalar | 583 | 387 | 1.50645995 | 0.66380789 | 583 | 1 |
| array64_unroll2 | scalar | 359 | 291 | 1.23367698 | 0.810584958 | 359 | 1 |
| array64_unroll4 | scalar | 279 | 243 | 1.14814815 | 0.870967742 | 279 | 1 |
| worksheet_dependencies | A | 25 | 22 | 1.13636364 | 0.88 | 26 | 1.04 |
| worksheet_unrenamed | A | 12 | 15 | 0.8 | 1.25 | 19 | 1.58333333 |
| bubble_sort_inner | A | 175 | 126 | 1.38888889 | 0.72 | 160 | 0.914285714 |
| array64 | A | 706 | 387 | 1.82428941 | 0.54815864 | 583 | 0.825779037 |
| array64_unroll2 | A | 514 | 291 | 1.76632302 | 0.56614786 | 359 | 0.69844358 |
| array64_unroll4 | A | 450 | 243 | 1.85185185 | 0.54 | 279 | 0.62 |
| worksheet_dependencies | B | 23 | 22 | 1.04545455 | 0.956521739 | 26 | 1.13043478 |
| worksheet_unrenamed | B | 12 | 15 | 0.8 | 1.25 | 19 | 1.58333333 |
| bubble_sort_inner | B | 169 | 126 | 1.34126984 | 0.74556213 | 160 | 0.946745562 |
| array64 | B | 642 | 387 | 1.65891473 | 0.602803738 | 583 | 0.908099688 |
| array64_unroll2 | B | 482 | 291 | 1.65635739 | 0.60373444 | 359 | 0.744813278 |
| array64_unroll4 | B | 434 | 243 | 1.78600823 | 0.559907834 | 279 | 0.642857143 |
| worksheet_dependencies | C | 27 | 22 | 1.22727273 | 0.814814815 | 26 | 0.962962963 |
| worksheet_unrenamed | C | 13 | 15 | 0.866666667 | 1.15384615 | 19 | 1.46153846 |
| bubble_sort_inner | C | 246 | 126 | 1.95238095 | 0.512195122 | 160 | 0.650406504 |
| array64 | C | 962 | 387 | 2.48578811 | 0.402286902 | 583 | 0.606029106 |
| array64_unroll2 | C | 738 | 291 | 2.53608247 | 0.394308943 | 359 | 0.486449864 |
| array64_unroll4 | C | 626 | 243 | 2.57613169 | 0.388178914 | 279 | 0.445686901 |

## Observations

- scalar: array loop cycles are 583 plain, 359 with unroll 2 and 279 with unroll 4 (2.090x plain/unroll-4 cycle ratio).
- A: array loop cycles are 706 plain, 514 with unroll 2 and 450 with unroll 4 (1.569x plain/unroll-4 cycle ratio).
- B: array loop cycles are 642 plain, 482 with unroll 2 and 434 with unroll 4 (1.479x plain/unroll-4 cycle ratio).
- C: array loop cycles are 962 plain, 738 with unroll 2 and 626 with unroll 4 (1.537x plain/unroll-4 cycle ratio).
- C window study, worksheet_dependencies: 35 cycles at 4 entries and 27 at 32 entries (1.296x ratio).
- C window study, worksheet_unrenamed: 18 cycles at 4 entries and 13 at 32 entries (1.385x ratio).
- C window study, bubble_sort_inner: 260 cycles at 4 entries and 246 at 32 entries (1.057x ratio).
- C window study, array64: 962 cycles at 4 entries and 962 at 32 entries (1.000x ratio).
- C window study, array64_unroll2: 738 cycles at 4 entries and 738 at 32 entries (1.000x ratio).
- C window study, array64_unroll4: 642 cycles at 4 entries and 626 at 32 entries (1.026x ratio).
- C window study, ready_bypass: 11 cycles at 4 entries and 9 at 32 entries (1.222x ratio).
- C window study, reclaim: 102 cycles at 4 entries and 54 at 32 entries (1.889x ratio).
- 8 of the 8 sweep workloads reach their best measured cycle count by an 8-entry window; increasing to 16/32 does not improve those cases. This is a result for these workloads and this conservative memory/control design, not a general limit of out-of-order processors.
- Unrolling performs the same 64 additions and memory updates with 387, 291 and 243 dynamic instructions (including setup/HALT). It reduces loop-control work and redirects, while the single ordered LSU still limits memory parallelism. A lower instruction count can reduce execution cycles even when IPC itself falls.
- For the plain array under C, 382 issue-idle cycles are attributed to control barriers and 63 to unit/memory-order restrictions. A larger window alone cannot remove the implementation's branch barriers or ordered-memory rule.

## Interpretation and metric definitions

- Primary comparisons measure the actual implemented models. Scalar operations occupy one EX/MEM stage, while default A/B/C logical latencies are integer 1, MUL 3, FADD 3, FMUL 5 and LSU 2. Speedup therefore includes timing-model changes as well as issue width.
- The latency-control experiment sets all A/B/C logical unit latencies to one. It controls this timing difference; scalar versus superscalar memory serialization, control barriers and pipeline structures still differ.
- The window study varies only C's combined window/ROB size (4, 8, 16, 32). Physical registers stay at 96, fetch depth at 8, and default unit latencies stay fixed. The primary C model has 64 physical registers; do not substitute its row for the sweep's 16-entry point.
- Idle breakdowns partition cycles with no execution issue, using this priority: conditional recovery, jump recovery, unit/memory-order resource, data, capacity, drain, control, frontend/other. Different causes can coexist; this is a declared attribution convention, not a unique causal proof or an additive CPI model. Cycles issuing one of two possible instructions are reported separately and are not classified as full-cycle stalls.
- Conditional branches predict not taken. A taken BEQ/BGEZ is counted as a misprediction. Recovery idle cycles run from its redirect until the first instruction issues on the redirected path. This is observed recovery time, not a counterfactual incremental penalty. Jumps are counted separately. Control barriers also stall correctly predicted branches; those waits are not labeled mispredictions.
- Scalar issue is observed at EX; A/B/C issue is the functional-unit launch. Scalar integer utilization includes load/store address computation, and its LSU occupancy is the MEM access. A/B/C utilization uses logical unit reservations, including launch. No integer-1 unit exists in scalar.
- Arithmetic is combinational with countdown latency wrappers in the superscalar cores. These are deterministic simulated cycle measurements, not hardware clock-frequency or wall-clock speedup claims. FP uses the documented simplified binary32 subset.

## Execution cycles

![Execution cycles](charts/cycles.png)

[Vector SVG](charts/cycles.svg)

## IPC

![IPC](charts/ipc.png)

[Vector SVG](charts/ipc.svg)

## Cycle speedup

![Cycle speedup](charts/speedup.png)

[Vector SVG](charts/speedup.svg)

## Functional-unit utilization

![Functional-unit utilization](charts/unit_utilization.png)

[Vector SVG](charts/unit_utilization.svg)

## Issue-idle breakdown

![Issue-idle breakdown](charts/idle_breakdown.png)

[Vector SVG](charts/idle_breakdown.svg)

## Window-size study

![Window-size study](charts/rob_sweep.png)

[Vector SVG](charts/rob_sweep.svg)

## Latency control

![Latency control](charts/latency_control.png)

[Vector SVG](charts/latency_control.svg)

## Loop unrolling

![Loop unrolling](charts/unrolling.png)

[Vector SVG](charts/unrolling.svg)

## Data and verification

CSV and readable Markdown tables are in `tables/`. Raw measurements, configurations and source SHA-256 hashes are in `measurements.json`. All simulation traces and compiler logs are under `build/performance/`. The source scripts and testbench instrumentation remain outside these generated directories.
