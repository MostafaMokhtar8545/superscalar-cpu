# Milestone 1 design specification and instruction encoding

This document records the implemented custom ISA, named ECE32 here. ECE32 is
MIPS-like but is not binary compatible with MIPS or RISC-V. The scalar baseline
and future superscalar core must preserve these architectural semantics.

## Architectural state

- 32-bit fixed-length instructions and 32-bit data.
- Integer registers `r0` through `r31`; `r0` always reads zero and discards writes.
- Floating-point registers `f0` through `f15`, all writable, including `f0`.
- Unified internal register tags: integer 0..31; FP 32..47. These tags are not
  physical renaming registers. Renaming is a later milestone.
- A 32-bit PC holding a byte address. Reset PC is zero; sequential PC is `PC+4`.
- Separate instruction and data memories, each 1024 words (4096 bytes) by default.
  Word accesses require aligned byte addresses 0..4092. No byte instructions or
  byte-order conversions are implemented; each hex-image line is one complete word.
- Reset synchronously clears registers, pipeline valid bits and counters. It does
  not erase either memory. Simulation reloads memory images before releasing reset.

There is no required ABI, stack pointer or reserved general-purpose register beyond
`r0`. Integer results wrap modulo 2^32; overflow does not raise an exception.

## Instruction fields

All instructions store their opcode in bits 31:26. Unused fields are generated as
zero by the assembler; hardware ignores unused fields. Invalid opcodes and FP
register indices 16..31 raise a simulation-visible processor fault.

```text
Register format:
  31       26 25       21 20       16 15       11 10            0
 +-----------+-----------+-----------+-----------+---------------+
 | opcode(6) | dest(5)   | sourceA(5)| sourceB(5)| unused(11)    |
 +-----------+-----------+-----------+-----------+---------------+

Immediate / memory / conditional branch format:
  31       26 25       21 20       16 15                         0
 +-----------+-----------+-----------+----------------------------+
 | opcode(6) | fieldA(5) | fieldB(5) | signed immediate(16)       |
 +-----------+-----------+-----------+----------------------------+

Jump format:
  31       26 25                                               0
 +-----------+--------------------------------------------------+
 | opcode(6) | signed displacement(26)                          |
 +-----------+--------------------------------------------------+
```

| Class | Bits 25:21 | Bits 20:16 | Bits 15:11 or 15:0 |
| --- | --- | --- | --- |
| Integer R / FP arithmetic | Destination | Source A | Source B in 15:11 |
| ADDI | Integer destination | Integer source | Signed immediate in 15:0 |
| LOAD / FLOAD | Destination in corresponding bank | Integer base | Signed byte offset |
| STORE / FSTORE | Value source in corresponding bank | Integer base | Signed byte offset |
| BEQ | Integer source A | Integer source B | Signed word displacement |
| BGEZ | Integer source | Unused | Signed word displacement |

FP register fields are five bits wide for consistent decoding, but only indices
0..15 are legal. `NOP` and `HALT` use only the opcode.

## Opcodes and operations

Let `A` and `B` be integer source values, `FA` and `FB` FP values, and `S16`
the sign-extended 16-bit immediate. Every register result is 32 bits.

| Decimal opcode | Instruction | Effect |
| --- | --- | --- |
| 0 | `NOP` | No architectural state change |
| 1 | `ADD rd, ra, rb` | `rd = A + B` |
| 2 | `SUB rd, ra, rb` | `rd = A - B` |
| 3 | `AND rd, ra, rb` | `rd = A & B` |
| 4 | `OR rd, ra, rb` | `rd = A | B` |
| 5 | `SLL rd, ra, rb` | Logical left shift by `B[4:0]` |
| 6 | `SRL rd, ra, rb` | Logical right shift by `B[4:0]` |
| 7 | `SRA rd, ra, rb` | Signed arithmetic right shift by `B[4:0]` |
| 8 | `ADDI rd, ra, imm` | `rd = A + S16` |
| 9 | `MUL rd, ra, rb` | Low 32 bits of `A * B` |
| 10 | `LOAD rd, base, offset` | Integer load from `base + S16` |
| 11 | `STORE rs, base, offset` | Integer store to `base + S16` |
| 12 | `BEQ ra, rb, label` | Branch if equal |
| 13 | `BGEZ ra, label` | Branch if signed `A >= 0` |
| 14 | `J label` | Unconditional PC-relative jump |
| 15 | `HALT` | Retire older instructions, stop, discard younger instructions |
| 16 | `FADD fd, fa, fb` | Simplified binary32 addition |
| 17 | `FMUL fd, fa, fb` | Simplified binary32 multiplication |
| 18 | `FLOAD fd, base, offset` | Load raw 32 bits to an FP register |
| 19 | `FSTORE fs, base, offset` | Store raw 32 FP register bits |

The conventional syntax `LOAD r1, 4(r2)` is also accepted, as are corresponding
STORE/FLOAD/FSTORE forms. Memory offsets are bytes, not word indices. FP loads
and stores perform no numeric conversion. A load into `r0` still performs the
access and address validation, but does not change a register.

Conditional branches use signed 16-bit word displacements and `J` uses a signed
26-bit word displacement. Both compute:

```text
target = PC + 4 + (signed_displacement * 4)
```

There are no branch delay slots. Numeric branch operands denote displacements;
labels denote instruction addresses and are converted by the assembler.
Example: `ADDI r1,r0,7` encodes as `0x20200007`; `ADD r3,r1,r2` as
`0x04611000`; `HALT` as `0x3c000000`.

## Simplified floating point

FP values use binary32 sign, exponent and fraction bit positions. Supported
arithmetic inputs are normal finite values and zero. This is not IEEE 754
compliance: rounding is toward zero, exponent-zero operands (including subnormals)
are treated as +0, underflow flushes to +0, overflow saturates to the signed
largest finite value, and exact zero results use +0. Exponent-255 arithmetic
inputs (NaN/Infinity encodings) fault. Loads and stores may transport any raw bits.

FADD aligns both 24-bit significands to an exact common 2^-149 scale, adds or
subtracts their magnitudes in a 278-bit datapath, normalizes, and truncates.
FMUL multiplies two 24-bit significands into 48 bits, normalizes and truncates.
The wide FADD is deliberately simple to verify and expensive in area. Both are
combinational EX operations in this baseline; no achievable clock rate is claimed.
The independent software oracle computes with exact rational numbers before
quantization. Future FP changes must update this contract and its oracle together.

## Fault boundary

Illegal instructions, invalid FP register indices, invalid FP arithmetic inputs,
and misaligned/out-of-range data accesses assert `faulted`. Instruction fetches
outside memory produce an illegal instruction, which faults only if it reaches
valid EX. Wrong-path instructions must be flushed without faults or stores.

Fault handling is a debug stop, not a precise architectural exception mechanism:
older in-flight instructions are not guaranteed to drain on a fault. No trap
vector, recovery, interrupts or operating-system execution is supported. Legal
benchmark programs must stay within the memory and FP input contract.

## Assembler and test directives

Labels end with `:`. Register and instruction names are case insensitive. Comments
start with `#` or `;`. Immediates accept signed decimal or `0x` notation and must
fit their encoded signed field. Image words are padded to 1024 entries.

| Directive | Purpose |
| --- | --- |
| `.data byte_address value` | Initialize a raw 32-bit data word |
| `.float byte_address decimal_value` | Initialize a binary32 data word using Python's float packing |
| `.expect rN value` / `.expect fN bits` | Hand-computed final register expectation |
| `.expect_mem byte_address value` | Hand-computed final memory expectation |
| `.expect_stalls count` | Expected number of scalar load-use stall cycles |
| `.expect_flushes count` | Expected taken-branch/jump redirect events |

Directives emit no instructions. `.float` is only an initializer, not an FP ALU
oracle. Expected FP results are written as explicit raw hex bits in directed tests.
