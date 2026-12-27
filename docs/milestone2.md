# Milestone 2: dual-issue in-order superscalar processor

## Implemented datapath

```mermaid
flowchart TB
    PC[Sequential predicted PC] --> IM[Instruction memory: 2 read ports]
    IM --> Q[Ordered fetch queue: 8 entries]
    Q --> D[2 decoders + pair RAW/WAR/WAW checks]
    D --> ISS[In-order prefix issue: 0, 1 or 2]
    SB[Issued-instruction scoreboard: 8 entries] -->|RAW/WAW + unit availability| ISS
    RF[32 integer + 16 FP registers: 4 reads / 2 writes] --> ISS
    SB -->|Ready-result forwarding| ISS
    ISS --> I0[Integer ALU 0 / MUL]
    ISS --> I1[Integer ALU 1 / MUL]
    ISS --> FP[One FADD / FMUL unit]
    ISS --> LSU[One load/store unit]
    LSU <--> MEM[Data memory]
    I0 --> SB
    I1 --> SB
    FP --> SB
    LSU --> SB
    SB --> WB[2 completion ports: A oldest / B oldest-ready]
    WB --> RF
    WB -->|Ordered stores| MEM
    WB -->|Taken branch flush / target| Q
    WB --> PC
```

`rtl/superscalar_core.v` is separate from the scalar pipeline, sharing its decoder,
integer ALU, FP ALU and data-memory module. `dual_instruction_memory.v` adds two
reads from one instruction bank. `superscalar_register_file.v` provides four
operand reads and two architectural write ports.

The fetch queue holds instructions in program order. Two heads are decoded each
cycle. If the first cannot issue, neither issues. If only the second is blocked,
the first issues and the second stays at the head for the next cycle. Up to two
new instructions refill the free queue entries at the same edge. An instruction
fetched at edge C may issue at edge C+1; there is no fetch-to-issue bypass.

## Timing, scoreboard and completion

| Operation | Default logical latency | Unit |
| --- | ---: | --- |
| Integer arithmetic/logic, ADDI, NOP, control | 1 | Either integer ALU |
| MUL | 3 | Either integer ALU |
| FADD | 3 | Shared FP unit |
| FMUL | 5 | Shared FP unit |
| LOAD/STORE/FLOAD/FSTORE | 2 | Shared LSU |

All units are nonpipelined for scheduling: a unit cannot accept another operation
until its logical execution interval ends. A result issued at edge C with latency
L can complete at edge C+L or later. Arithmetic is computed from captured issue
operands, and countdown registers model the occupied execution interval. These
are synthesizable datapath/control structures with behavioral timing wrappers;
they are not physical multi-stage FP/multiplier pipelines or a timing-closure claim.

Each issued instruction receives a sequence number and a free scoreboard entry
containing its PC, opcode, destination, result, store data/address, unit and timer.
A ready result releases its execution unit even if write-back is delayed. An
entry is freed when it completes. Freed entries are reused on the next edge,
which may create a capacity bubble. Parameters set the fetch queue depth, entry
count and unit latencies; depths must be at least two, and latencies positive.

- **A (`POLICY=0`)**: complete up to two oldest outstanding entries, in order,
  only when ready. A slow oldest result can delay ready younger results.
- **B (`POLICY=1`)**: complete up to two oldest ready eligible entries, allowing
  younger independent results to update architectural state first.

Completion means architectural register write-back or store visibility here.
There is no additional in-order retirement stage in policy B. This table is not
a register-renaming ROB: it has no physical register map, speculative retirement
or out-of-order issue. Those mechanisms belong to Milestone 3.

## Dependency resolution

| Hazard | Detection and action |
| --- | --- |
| Pair RAW | If instruction 2 reads instruction 1's destination, issue only instruction 1. Retry instruction 2 next cycle. No same-group combinational result chaining. |
| Outstanding RAW | Wait for the producer timer to reach zero, then forward its held result to the new instruction, even if A has not written it back yet. |
| Pair WAR | Detect it and permit the pair when otherwise legal. Both instructions capture their old source values at issue, before the younger destination write occurs. |
| WAR across cycles | Earlier instructions have already captured all operands. No deferred operand reads remain to be overwritten. |
| Pair WAW | Split the pair so the younger writer cannot complete before the older writer. |
| Outstanding WAW | Hold the younger writer until the older writer has completed. This ensures at most one outstanding writer per architectural register. |
| Structural conflict | Choose free integer units; reject a second FP/LSU instruction or any operation whose unit remains occupied. |

The r0 zero-register exception and separate integer/FP tags are applied throughout.
FP f0 remains writable. Multiport register reads also bypass simultaneous
completion writes. NOP and control instructions use an integer-unit slot.

## Memory, branches and HALT

All memory instructions are serialized through the single LSU until completion,
including loads. Store data and address are captured at issue; memory changes
only at completion. A later load cannot issue while an older memory operation is
outstanding. This conservative rule handles aliases without a speculative LSQ.

Fetch predicts not taken and may queue the sequential path. Once a branch, jump,
HALT or detected fault issues, no younger instruction may issue until it completes.
A control instruction also waits for all older issued work before completing.
An older normal instruction may issue alongside a branch/HALT in lane 2; nothing
may issue after a lane-1 control instruction in the same group. A taken branch
flushes the fetch queue and redirects PC. A not-taken branch retains queued work.

This limits control speculation to fetch/decode, simplifying wrong-path safety:
no younger store, exception or register write can escape. HALT drains all older
work, discards queued younger instructions and remains quiescent until reset.
The existing simplified FP contract and debug fault interface are unchanged.

## Verification

Run `make test-m2` to regenerate A/B results, waveforms and execution tables
under `results/milestone2/`. Use `make test-scalar` for the scalar baseline.

Every A/B run checks dynamic issue order and PC/instruction identity, each
completion's sequence and result, all 48 final registers, all 1024 memory words,
latency lower bounds, nonoverlapping unit occupancy, ordered memory issue, and
counter consistency. A completion records must be globally ordered; B's demo
must show a real inversion. Directed tests additionally require observed pair
hazard detection, simultaneous safe WAR issue, dual integer issue, long-latency
WAW waiting, and actual FP/integer/LSU resource conflicts. The harness checks
quiescence for three negative edges after HALT. Compile output has no warnings.

| Program | Completed | A cycles | B cycles | Observed distinction |
| --- | ---: | ---: | ---: | --- |
| completion_demo | 7 | 12 | 8 | B writes the younger integer result before FMUL, releasing a WAW interlock early |
| hazards_demo | 10 | 17 | 17 | B completes independent integer work early, but the dependent path still determines total time |
| dual_integer | 7 | 6 | 6 | Three cycles issue two integer instructions together |

In the completion demo, I0 (FMUL) and I1 (ADDI) issue together in cycle 2. A
completes both in cycle 7. B completes I1 in cycle 3 and I0 in cycle 7. The next
writer of r1 can therefore issue in B's cycle 4 instead of A's cycle 8. Both end
with r1=2, r2=4 and memory[0]=4.


## Counters and final evidence

The testbench measures total cycles, completed instructions, dual-issue cycles,
RAW/WAW/resource pressure, control wait cycles, detected pair hazards, redirects
and per-unit occupied cycles. CPI and IPC include startup and draining. NOP and
HALT count as completed instructions. Hazard-pressure counters can overlap and
include a blocked second issue position; they are not an exclusive partition of
all elapsed cycles. Redirect count is a misprediction event count, while control
wait includes correctly predicted branch/HALT barriers too.

Unit utilization is occupied execution cycles divided by elapsed cycles. The
runner independently checks occupied-cycle totals against issued operations and
their configured latencies. Ready results waiting for write-back do not occupy
execution units. Speedup uses a fresh run of the unchanged Milestone 1 scalar
core on the same program. Its one-cycle arithmetic/memory model differs from
Milestone 2's logical latencies and conservative memory/control rules; therefore
the ratio includes those model changes and does not isolate issue width. Some
memory/FP programs are slower than the scalar baseline. A/B comparisons use the
same unit timing and are directly comparable.

- [Measured cycle-by-cycle tables](../results/milestone2/execution_tables.md)
- [All policy metrics and scalar comparisons](../results/milestone2/summary.csv)
- [Machine-readable verification record](../results/milestone2/verification.json)
- [Completion demo A waveform](../results/milestone2/completion_demo_A.vcd)
- [Completion demo B waveform](../results/milestone2/completion_demo_B.vcd)
- [Hazards demo A waveform](../results/milestone2/hazards_demo_A.vcd)
- [Hazards demo B waveform](../results/milestone2/hazards_demo_B.vcd)

The four issue/completion CSV pairs next to the waveforms retain exact sequence,
PC, instruction and cycle information. `make waves-m2` opens the B completion
waveform on a graphical desktop. Useful signals are `issue_valid`,
`completion_valid`, the packed `issue_sequence0/1` and `complete_sequence0/1`
probes, `dut.unit_busy`, `dut.pair_raw/war/waw`, `dut.raw_block`, `dut.waw_block`,
`dut.control_pending`, `dut.redirect`, `cycles` and `completed`.

The saved VCDs are validated as nonempty simulation traces; GTKWave GUI inspection,
formal verification, synthesis, area and timing closure have not been performed.
