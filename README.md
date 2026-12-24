# ECE447 processor project

The ISA components and five-stage scalar processor are implemented in `rtl/`.
The assembler and sequential reference are in `scripts/`.

Compile the scalar core with Icarus Verilog:

```sh
iverilog -g2012 -I rtl -s scalar_core -tnull rtl/*.v
```

See [instruction encoding](docs/encoding.md) and [scalar architecture](docs/architecture.md).
