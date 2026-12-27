# Performance instrumentation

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
