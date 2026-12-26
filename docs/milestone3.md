# Milestone 3: register renaming and out-of-order issue

## Rename and register lifetime

Up to two instructions rename in program order into the ROB. Source tags are
read before updating each destination. A writing instruction allocates a new
physical register, remembers the previous mapping in its ROB entry, marks the
new destination not ready, and updates the speculative map.

The second instruction sees a bypass of the first instruction's map update.
Therefore a same-pair RAW reads the first instruction's new tag. A same-pair WAW
allocates two different destinations and records the first new tag as the second
writer's stale tag. For WAR, the older reader keeps the old tag even when the
younger writer renames the same architectural register.

If the ROB or physical pool cannot accept both instructions, rename consumes
only the available prefix and retains the other instruction in the fetch queue.
No physical register is allocated for NOP, stores, branches, HALT, invalid
instructions or writes to integer r0. Freed registers become available the next
cycle; same-edge free/reallocation is intentionally omitted.

A stale physical destination is freed only when its replacing writer commits.
At that point all older readers have committed too, so none can still require
the old value. The new destination remains owned by the committed map until a
later replacing writer commits. Two commits writing the same architectural
register preserve the younger mapping and free both stale versions correctly.

## Wakeup, execution, completion and commit

Every valid, unissued ROB entry is a waiting instruction. Readiness uses its
physical source tags, physical ready bits and the two current completion
broadcasts. The selector scans for the oldest ready operation with an available
unit, then selects a second using the remaining resources. A blocked older entry
does not block younger independent work. There is no same-cycle issue-result
chaining; a dependent operation waits for its producer's configured completion.

The functional units and logical latencies are unchanged from Milestone 2:
two integer ALUs (ordinary operations 1 cycle, MUL 3), one FP unit (FADD 3,
FMUL 5), and one LSU (2). Units are nonpipelined for scheduling. Arithmetic is
combinational with countdown/occupancy wrappers, rather than physical multistage
FP or multiplier pipelines. An issued operation with latency L can complete L
cycles later. Two oldest finished operations publish physical results and set
their ROB entries done; consumers can use those broadcasts on the same edge.

Commit is separate and ordered. It considers only the ROB head and the next
entry, requiring a completed result. Completion-to-commit bypass is omitted:
commit occurs at least one edge after completion. Only commit updates the
architectural map, releases stale registers and changes data memory. A fast
younger result may complete early while its architectural effect waits for
older instructions. CPI/IPC use committed instructions, including NOP and HALT.

## Memory, control and faults

Memory instructions issue in program order: a later memory instruction waits
until every older memory entry has committed. Store address/data are calculated
at issue but become visible only at commit. This conservative ordering handles
aliases without speculative loads, a separate LSQ or store forwarding.

Fetch predicts not taken. Once a branch/jump/HALT is renamed, a control barrier
prevents any younger instruction from renaming. Already queued sequential-path
instructions stay in fetch storage. The control instruction may execute early,
but its effect occurs only at in-order commit. A taken branch flushes the fetch
queue and redirects PC; a not-taken branch preserves the queue. At redirect the
ROB is drained and speculative/committed maps agree. Thus no rename checkpoints
or physical-register rollback machinery are required. HALT commits after all
older work and remains quiescent until reset.

Runtime faults are recorded in the ROB and reported only at the head. The faulty
instruction and all younger instructions have no architectural effect. Tests
include younger stores and register results that finish before an older FP fault
but never commit. This is a precise debug stop; there is no trap handler,
interrupt delivery or resume mechanism. FP numerical behavior remains the
documented simplified binary32 subset.

## Verification

Run `make test-m3` to check policy C against the sequential reference and
regenerate WAR/WAW traces and waveforms under `results/milestone3/`.

The C harness checks each cycle that maps are valid/unique and never point to
free registers, live physical sources have not been reclaimed, live destinations
are distinct, the free count equals `PHYS_REGS - 48 - live_writers`, and ROB
occupancy matches its valid entries. At HALT it checks all extra physical
registers have been returned. Commit records must be ordered; issue/completion
records must contain exactly the same dynamic instructions. The runner checks
unit occupancy in actual issue order, latency bounds, memory ordering, counter
consistency, every committed value, and the complete final register/memory state.
