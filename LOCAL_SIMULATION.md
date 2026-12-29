# Local simulation without sudo

Icarus Verilog 12.0 and GTKWave 3.3.116 are unpacked under `.tools/hdl/`.
The packages are from the configured Ubuntu 24.04 repository and run locally
without a system-wide installation.

From the Advanced_computer_architecture folder, enable them in each new Fish terminal:

```fish
source proj/tools-env.fish
```

For Bash terminals:

```bash
source proj/tools-env.sh
```

Then use `iverilog`, `vvp`, and `gtkwave` normally. For example, once you have
files named `design.v` and `testbench.v` in your current directory:

```bash
iverilog -g2012 -o simulation design.v testbench.v
vvp simulation
gtkwave waves.vcd
```

The testbench must call `$dumpfile("waves.vcd")` and `$dumpvars` to produce
the waveform file. GTKWave needs access to a graphical desktop.

The wrappers supply paths to the locally unpacked compiler support files,
simulation modules, and GTKWave libraries. Keep `.tools/hdl/` together if
moving this installation. It targets Ubuntu 24.04 on x86-64.

The supplied `.gitignore` excludes `.tools/` from version control; keep the
environment script and this guide.

A counter testbench compiled, passed its checks in `vvp`, and produced a nonempty
VCD waveform. GTKWave's shared-library dependencies resolve; graphical waveform
viewing has not been verified in this environment. Launch GTKWave from a desktop
terminal with an available graphical display.
