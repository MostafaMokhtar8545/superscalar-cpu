# Scalar verification

Run `make test-scalar` to compile and verify the scalar processor.
Run `make test-m2` for policies A/B. Results are generated locally.

## Verification method

1. Assemble `.asm` into separate, fully padded instruction and data images.
2. Execute the same instruction words in a sequential Python model with no
   pipeline, forwarding or stall implementation.
3. Check hand-computed `.expect` and `.expect_mem` assertions against that model.
4. Run the RTL under `tb/tb_scalar.v`, recording every retired instruction's PC,
   instruction word, register write and store operation.
5. Compare every retirement with the oracle. Unused sideband fields are ignored
   when their write-enable is false.
6. Compare all 48 architectural registers and all 1024 data-memory words at HALT.
7. Check committed counts, explicit stall/redirect expectations, and the scalar
   timing identity `cycles = committed + 4 + stalls + 2*redirects`.
8. Independently count active clocks, retirements, stalls and redirects in the
   testbench, and compare those counters with the core counters.
9. Continue clocking for three negative edges after HALT to check that HALT stays
   asserted and no further retirement occurs.

FP oracle arithmetic uses Python `Fraction` for exact rational addition and
multiplication before applying the documented output quantization. It does not
copy the RTL's wide fixed-scale adder or significand multiplier implementation.
FP vectors mix seeded finite encodings with boundary values, signed zeros,
subnormals, cancellation, extreme exponents, overflow and underflow.

## Generated output

The scalar summary is written to `results/milestone1.csv` and
`results/milestone1.json`. Per-test images, traces and state dumps are
written under `build/`. These generated outputs are excluded from Git.
