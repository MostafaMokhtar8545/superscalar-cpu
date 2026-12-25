# ECE447 processor project

The scalar and dual-issue A/B implementations are available.

```sh
make test-scalar
make test-m2
make test
```

Python, Make, Icarus Verilog and vvp are required. GTKWave is optional.
Test outputs are regenerated under ignored `build/` and `results/` folders.

See [ISA](docs/encoding.md), [scalar architecture](docs/architecture.md),
[verification](docs/verification.md) and [A/B design](docs/milestone2.md).
