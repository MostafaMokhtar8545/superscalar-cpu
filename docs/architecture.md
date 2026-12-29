# Processor architecture

The scalar baseline is documented below. The A/B design is in
[Milestone 2](milestone2.md); the implemented renaming/window/ROB design and
current all-policy entry point are in [Milestone 3](milestone3.md).

## Implemented scalar baseline

```mermaid
flowchart LR
    PC[PC] --> IM[Instruction memory]
    IM --> IFID[IF/ID]
    IFID --> DEC[Decode]
    DEC --> RF[32 integer + 16 FP registers]
    RF --> IDEX[ID/EX]
    DEC --> IDEX
    IDEX --> FWD[Operand forwarding]
    FWD --> INT[Integer ALU / multiply]
    FWD --> FP[Simplified FP add / multiply]
    FWD --> BR[Branch compare / target]
    INT --> EXMEM[EX/MEM]
    FP --> EXMEM
    FWD -->|Store value| EXMEM
    EXMEM --> DM[Data memory]
    DM --> MEMWB[MEM/WB]
    EXMEM --> MEMWB
    MEMWB -->|Write-back| RF
    EXMEM -.->|Newest ALU result| FWD
    MEMWB -.->|WB result, including loads| FWD
    BR -->|Taken: redirect and flush| PC
    DEC --> HZ[Load-use detection]
    IDEX --> HZ
    HZ -->|Hold PC and IF/ID; bubble ID/EX| IDEX
```

| Stage | Work and state |
| --- | --- |
| IF | Read one instruction at PC, predict sequential PC+4, latch IF/ID |
| ID | Decode, read two operands, perform WB-to-ID bypass, latch ID/EX |
| EX | Forward newest operands, run integer/FP ALU or address calculation, resolve control flow |
| MEM | Read data combinationally; stores update memory at the edge ending this stage |
| WB | Write one architectural register, emit retirement trace, count completion, recognize HALT |

All pipeline registers have a valid bit. Bubble contents do not produce effects.
All arithmetic has one EX stage, including MUL/FADD/FMUL, through combinational
logic. No multicycle execution or speculative memory operations are modeled.

### Dependencies and bypasses

EX/MEM ALU results have priority over MEM/WB results when both match the same
source. Load addresses are never forwarded as load values. A load immediately
followed by a consumer holds PC and IF/ID for one cycle and inserts a bubble in
ID/EX. On the following cycle, the consumer receives the load result from MEM/WB.
This applies to arithmetic, address bases, store data and branch comparisons,
including FP register dependencies. WB-to-ID bypass handles register reads on the
same edge as write-back. Register zero is excluded from producer matching.

In this fixed-latency, single-issue, in-order machine, WAR and WAW cannot reorder
architectural effects. Scalar tests exercise overlapping names, but explicit
multi-issue RAW/WAR/WAW and resource checking belongs to Milestone 2. No scalar
rename map or artificial WAR/WAW stall is needed.

### Control and stores

Prediction is always not taken. A taken conditional branch or jump resolves in
EX, redirects PC and clears both younger pipeline valid bits. Redirect cost is
two cycles. A not-taken conditional branch has no extra penalty. Forwarded values
feed comparisons, preventing branches from observing stale registers.

HALT stops fetching when it reaches EX and clears younger instructions. It retires
only after older instructions have progressed through MEM/WB. `halted` then stays
high and register writes, stores and retirement stop until reset.

Stores become visible in MEM and appear in the retirement trace one cycle later.
They remain in program order in this scalar machine. It has no precise exceptions;
a future speculative core must hold stores until in-order commit.

### Interfaces and instrumentation

`scalar_core(clk, reset, ...)` exposes `halted`, `faulted`, retirement PC/instruction,
register destination/value, store address/value, and counters. The simulation
harness initializes `imem.words` and `dmem.words` using memory images. These are
behavioral simulation memories, not a defined external cache/bus interface.

`cycles` counts every active clock from reset release through HALT retirement.
`committed` counts every valid retired instruction, including explicit NOP and HALT.
`data_stalls` counts load-use bubbles. `branch_flushes` counts taken branch/jump
redirects, not the number of squashed instructions. CPI = cycles/committed and
IPC = committed/cycles. For legal terminating programs:

```text
cycles = committed + 4 + data_stalls + 2 * branch_flushes
```

Four cycles account for filling/draining the five-stage pipeline. The regression
checks this identity as well as directed stall and redirect counts.

## Original all-policy target diagram

This is the target diagram recorded for Milestone 1. Milestone 2 now implements
the A/B path with the details in its own specification. The rename/window/ROB
path for policy C is now implemented as described in Milestone 3. This original
planning diagram is retained for context; the milestone-specific diagrams show
the implemented control and memory ordering choices.

```mermaid
flowchart TB
    PC[PC + static branch prediction] --> FETCH[Instruction memory: fetch up to 2]
    FETCH --> DECODE[Decode up to 2 + dependency / resource checks]
    DECODE --> POLICY{Selected issue policy}
    POLICY -->|A/B: in-order| IQ[Ordered issue queue / scoreboard]
    POLICY -->|C| RENAME[Rename map + physical-register free list]
    RENAME --> WINDOW[Instruction window: wakeup + oldest-ready select]
    RENAME --> ROB[Reorder buffer: program order]
    IQ --> OPERANDS[Register / physical operand reads]
    WINDOW --> OPERANDS
    OPERANDS --> A0[Integer ALU 0]
    OPERANDS --> A1[Integer ALU 1]
    OPERANDS --> FP[FP add / multiply unit]
    OPERANDS --> LSU[Load/store unit + ordered memory queue]
    LSU <--> DM[Data memory]
    A0 --> WB[Result arbitration / forwarding / wakeup]
    A1 --> WB
    FP --> WB
    LSU --> WB
    WB -->|A: ordered completion| ORDER[Completion ordering control]
    WB -->|B: out-of-order completion| ARCH[Architectural state]
    ORDER --> ARCH
    WB -->|C: results ready| ROB
    WB --> PHYS[Physical register file]
    PHYS --> OPERANDS
    ROB --> COMMIT[In-order commit + committed rename map]
    COMMIT --> ARCH
    COMMIT -->|Release committed stores| LSU
    WB -->|Branch outcome| RECOVERY[Flush + branch recovery]
    RECOVERY --> PC
    RECOVERY --> RENAME
    RECOVERY --> WINDOW
    RECOVERY --> ROB
```

The two-wide limit applies to issue across all units, not two instructions per
unit. The target has two integer ALUs, one FP unit and one LSU. Milestone 2 sets
the A/B queue depths, latency parameters and two completion ports. Milestone 3
sets physical-register counts and policy C scheduling/commit parameters.

Policy A permits only in-order issue/completion. Policy B issues in order but lets
ready results complete out of order, so it needs RAW/WAR/WAW and resource tracking.
Policy C renames destinations, schedules ready instructions out of order and
allows execution to finish out of order. Its architectural commit remains in
order through the ROB. Execution completion and architectural commit are different
events; this reconciles the policy wording with Milestone 3's commit requirement.

The implemented policy C LSU preserves memory order and releases stores only at
commit. Its control-dispatch barrier prevents wrong-path rename allocations, so
branch redirects clear only the fetch queue and require no rename-map checkpoint.
