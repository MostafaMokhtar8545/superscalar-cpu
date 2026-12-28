# Mandatory benchmark programs

The required benchmark programs are present and verified on the scalar baseline
and policies A, B and C. This completes benchmark implementation and correctness
checking; final performance analysis, charts, report and presentation are separate
work.

## Run

```bash
make test-benchmarks  # Build four models and verify every benchmark/input case
make test             # Previous milestone regressions plus benchmark verification
make clean            # Remove temporary traces/images/caches; retain final results
```

The saved [verification record](../results/benchmarks/verification.json) reports
**6 benchmark families, 27 input cases, 108 RTL runs and 28,924 checked
instructions**. The same source program and input are used for all four models.
No RTL or ISA changes were required.

## Programs

| Requirement | Source | Coverage |
| --- | --- | --- |
| Twelve-operation dependency program | [worksheet_dependencies.asm](../programs/milestone2/worksheet_dependencies.asm) | Existing translated course body and hand-computed final values |
| Eight-operation renaming program | [worksheet_unrenamed.asm](../programs/milestone2/worksheet_unrenamed.asm) | Same body under unrenamed A/B and hardware-renamed C |
| Bubble-sort inner loop | [bubble_sort_inner.asm](../programs/benchmarks/bubble_sort_inner.asm) | Lecture compare-and-swap pass, including swap counter |
| Plain array loop | [array64.asm](../programs/tests/array64.asm) | 64 elements, one element per iteration |
| Array loop unrolled by 2 | [array64_unroll2.asm](../programs/benchmarks/array64_unroll2.asm) | 64 elements, two elements per iteration |
| Array loop unrolled by 4 | [array64_unroll4.asm](../programs/benchmarks/array64_unroll4.asm) | 64 elements, four elements per iteration |

The existing directed hazard programs and random instruction tests remain part
of the earlier milestone regressions. The worksheet mappings, dependency lists
and before/after renaming evidence remain in [Milestone 2](milestone2.md) and
[Milestone 3](milestone3.md).

## Array loops

All three programs implement 32-bit integer `x[i] = x[i] + s` over exactly 64
words at byte addresses 256..508. Their canonical input is `x[i] = 3*i - 50` and
`s = 7`, giving `x[i] = 3*i - 43`. Their three-instruction setup is identical.
The unrolled bodies explicitly load two/four different temporary registers,
perform the additions, then store the results before advancing by 8/16 bytes.
There is no remainder loop because this benchmark's 64 elements are divisible
by both unrolling factors.

| Version | Loop iterations | Array loads | Array stores | Dynamic instructions including setup/HALT |
| --- | ---: | ---: | ---: | ---: |
| Plain | 64 | 64 | 64 | 387 |
| Unroll 2 | 32 | 64 | 64 | 291 |
| Unroll 4 | 16 | 64 | 64 | 243 |

These are structural counts, not execution-cycle or speedup claims. A separate
high-level calculation checks every output as `(input + s) mod 2^32`. Tests use
the canonical input, zero/negative scalars, positive/negative wraparound at signed
limits, and seeded random 32-bit data with scalar -32768. The harness varies only
input memory and the setup ADDI constant; each version's loop body is unchanged.
Guard words at byte addresses 252 and 512 detect writes beyond the array.

## Lecture bubble-sort pass

The source is the C loop and assembly example on slides 20-21 of
[SuperScalar Processors lecture 3](../../lecs/3-SuperScalar%20Processors.pdf):

```c
for (i = 0; i < last; i++) {
    if (a[i] > a[i+1]) {
        temp = a[i];
        a[i] = a[i+1];
        a[i+1] = temp;
        change++;
    }
}
```

This benchmark executes **one inner pass**. It preserves the lecture's register
roles and memory-access sequence, rather than adding an outer full-sort loop.
The canonical input `[7, 2, 9, 1, 5, 0, -3, 4]` becomes
`[2, 7, 1, 5, 0, -3, 4, 9]`, with six swaps.

`memory[240]` stores `last = element_count - 1`, and the array starts at byte
address 256. The default source initializes eight elements; the harness also
tests 1 and 64 elements. r4=last, r5=change, r6=i, r7=&a[i], r3=temporary address,
and r8/r9 hold adjacent values. r5 starts at zero.

The ISA has no BLE/BLT instructions. MOVE uses ADD with r0; the loop limit uses
BEQ/J. The signed value comparison first checks the signs using SRA. Different
signs decide the comparison directly; same-sign values can safely use SUB/BGEZ
without signed overflow. This handles INT_MIN/INT_MAX correctly without new ISA
features. A pre-loop guard makes the single-element case perform no comparisons.

An independent Python adjacent-swap loop checks the final array and swap count.
The seven inputs are canonical, already sorted, reverse sorted, equal elements,
signed extremes, a single element and a seeded random 64-element array. The
checker also requires exactly `2*last` array loads and `2*swaps` stores, plus one
parameter load, and unchanged guard words on either side of the array.

## Verification and retained outputs

`scripts/run_benchmarks.py` reuses the existing full trace/state validators for
all four models. For the new loops it also checks the independent high-level
algorithm against the ISA oracle before simulation, then checks the actual
post-simulation memory against that result. Every run validates all 48 registers
and 1024 data words; the C checks additionally cover rename/commit ordering and
physical-register ownership through its existing harness.

Canonical checked-in assertions are verified separately before creating input
variants. Thus a program cannot pass solely because RTL and the ISA oracle make
the same algorithmic mistake. Loop counts, load/store counts, swap counts,
pointer endpoints and guard words are checked explicitly.

The final JSON contains each input case, expected output, model coverage and
verification totals. Temporary memory images, execution traces, state dumps and
simulator logs are under `build/` and can be regenerated with the command above.
Benchmark runs do not overwrite the saved Milestone 1/2/3 evidence. The final
report, performance sweeps and presentation are not generated by this target.
