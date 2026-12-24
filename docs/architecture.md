# Processor architecture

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
