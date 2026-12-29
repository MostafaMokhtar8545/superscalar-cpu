# ECE447 superscalar processor project

Milestone 3 adds register renaming, out-of-order issue/completion and in-order
commit. `processor_core` selects A, B or C through its `POLICY` parameter. The
scalar baseline and existing A/B cores remain available and regression-tested.

## Run

From this directory:

```bash
make test         # Verify scalar baseline and policies A/B/C
make test-benchmarks # Verify all mandatory benchmark programs and boundary inputs
make performance  # Generate verified policy comparisons, parameter sweeps, tables/charts
make performance-plots # Redraw tables/charts from saved measurements
make clean-performance # Remove generated performance output only
make test-m3      # Verify C, renaming proofs, parameter variants and policy selector
make waves-m3     # Run C verification and open the WAR demonstration waveform
make test-m2      # Verify A/B; export final waveforms and execution tables
make waves-m2     # Run A/B verification and open the policy B completion demo
make test-scalar  # Original Milestone 1 regression
make clean        # Remove temporary builds/caches; preserve final results
make clean-all    # Remove all generated builds, test results and performance output
```

Python 3.10+, Make, Icarus Verilog and vvp are required. GTKWave is optional for
viewing waveforms. The Makefile automatically uses the tools in `.tools/hdl/bin/`
when present, otherwise the tools on PATH. See [local tool setup](LOCAL_SIMULATION.md).
The regression scripts use the Python standard library. Performance charts also
require the plotting dependencies installed by `make performance-setup`.

To assemble a program without running the processor:

```bash
python3 scripts/assemble.py programs/tests/arithmetic.asm --output build/my_program
```

To verify another program and save its waveform:

```bash
python3 scripts/run_tests.py --sim build/scalar.vvp \
    --vvp .tools/hdl/bin/vvp --program programs/tests/arithmetic.asm --waves
```

Run `make test-scalar` first to build the scalar simulator. Without the local tools,
use `--vvp vvp`. Every test checks the retirement trace, all 48 registers, and all
1024 data words against a sequential Python oracle. Directed programs also contain
hand-computed expectations. A mismatch, CPU fault or timeout fails the command.

## Design and deliverables

A saved verification and performance snapshot is included under `results/` so
tables and charts can be viewed directly on GitHub. Run `make test` and
`make performance` to regenerate these outputs.

- [Reproducible performance workflow and cleanup](docs/performance.md)
- [Generated performance report](results/performance/report.md)
- [Mandatory benchmarks and correctness checks](docs/benchmarks.md)
- [Milestone 3 requirements, design and complexity audit](docs/milestone3.md)
- [Measured WAR/WAW removal and worksheet execution evidence](results/milestone3/renaming_evidence.md)
- [Policy C verification summary](results/milestone3/verification.json)
- [Milestone 2 design, requirement checklist and verification](docs/milestone2.md)
- [Measured execution tables for two programs under A and B](results/milestone2/execution_tables.md)
- [Policy comparison and baseline measurements](results/milestone2/summary.csv)
- [Design specification and instruction encodings](docs/encoding.md)
- [Scalar and target superscalar block diagrams](docs/architecture.md)
- [Verification strategy and recorded results](docs/verification.md)

| Directory | Contents |
| --- | --- |
| `rtl/` | Scalar and superscalar cores, pair checks, register files, ALUs, memories |
| `tb/` | Scalar and dual-issue harnesses with traces, counters and state checks |
| `programs/` | Directed programs, course worksheet translations, array benchmark |
| `scripts/` | Assembler, sequential oracle and scalar/A/B/C regression runners |
| `docs/` | Specification, diagrams, verification notes |
| `results/` | Saved verification evidence, performance reports, tables and charts |
| `build/` | Generated images, logs, traces, state dumps and waveforms; ignored by Git |

## Scope

All cores execute the same 20 instructions with 32 integer and 16 FP registers.
`processor_core.POLICY=0/1/2` selects A/B/C. A/B retain in-order issue; C uses a
64-entry physical register bank, alias map, 16-entry combined waiting window/ROB,
oldest-ready two-wide issue and two-wide ordered commit. All superscalar policies
have two integer ALUs, one FP unit and one LSU. Default logical latencies are
integer 1, MUL 3, FADD 3, FMUL 5 and load/store 2 cycles.

The mandatory benchmark programs are implemented and verified. `make performance`
generates policy comparisons, a controlled window-size study, a latency-control
experiment, tables, charts and analysis. The final course PDF report and submission
packaging remain separate work. FP behavior is the documented simplified binary32 subset. Latencies are modeled
with unit reservations/countdown registers around combinational arithmetic;
FPGA timing, synthesis area and full IEEE 754 compliance are unverified.

`make clean` removes `build/` and Python caches while preserving saved results.
`make clean-performance` removes only performance results and temporary performance
runs. `make clean-all` removes `build/`, all of `results/`, and Python caches;
rerun `make test` and `make performance` to recreate them. All cleanup targets
preserve source, documentation and the installed dependencies under `.tools/`.
