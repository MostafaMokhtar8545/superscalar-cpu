PYTHON ?= python3
IVERILOG ?= $(if $(wildcard .tools/hdl/bin/iverilog),.tools/hdl/bin/iverilog,iverilog)
VVP ?= $(if $(wildcard .tools/hdl/bin/vvp),.tools/hdl/bin/vvp,vvp)
GTKWAVE ?= $(if $(wildcard .tools/hdl/bin/gtkwave),.tools/hdl/bin/gtkwave,gtkwave)
PERFORMANCE_PYTHON ?= .tools/performance-venv/bin/python
RTL := $(wildcard rtl/*.v)

.PHONY: all test test-scalar test-m2 test-m3 test-benchmarks waves-m2 waves-m3 clean clean-all performance performance-plots performance-setup clean-performance
all: test

build/scalar.vvp: $(RTL) rtl/isa.vh tb/tb_scalar.v
	mkdir -p build
	$(IVERILOG) -g2012 -Wall -Wno-timescale -I rtl -s tb_scalar -o $@ $(RTL) tb/tb_scalar.v

test-scalar: build/scalar.vvp
	$(PYTHON) scripts/run_tests.py --sim build/scalar.vvp --vvp $(VVP)

build/superscalar_A.vvp: $(RTL) rtl/isa.vh tb/tb_superscalar.v
	mkdir -p build
	$(IVERILOG) -g2012 -Wall -Wno-timescale -Wno-sensitivity-entire-array -I rtl -s tb_superscalar -Ptb_superscalar.POLICY=0 -o $@ $(RTL) tb/tb_superscalar.v

build/superscalar_B.vvp: $(RTL) rtl/isa.vh tb/tb_superscalar.v
	mkdir -p build
	$(IVERILOG) -g2012 -Wall -Wno-timescale -Wno-sensitivity-entire-array -I rtl -s tb_superscalar -Ptb_superscalar.POLICY=1 -o $@ $(RTL) tb/tb_superscalar.v

test-m2: build/scalar.vvp build/superscalar_A.vvp build/superscalar_B.vvp
	$(PYTHON) scripts/run_milestone2.py --vvp $(VVP) --iverilog $(IVERILOG)

build/ooo_C.vvp: $(RTL) rtl/isa.vh tb/tb_ooo.v
	mkdir -p build
	$(IVERILOG) -g2012 -Wall -Wno-timescale -Wno-sensitivity-entire-array -I rtl -s tb_ooo -o $@ $(RTL) tb/tb_ooo.v

test-m3: build/ooo_C.vvp build/scalar.vvp build/superscalar_B.vvp
	$(PYTHON) scripts/run_milestone3.py --vvp $(VVP) --iverilog $(IVERILOG)

test-benchmarks: build/scalar.vvp build/superscalar_A.vvp build/superscalar_B.vvp build/ooo_C.vvp
	$(PYTHON) scripts/run_benchmarks.py --vvp $(VVP)

test: test-scalar test-m2 test-m3 test-benchmarks

waves-m2: test-m2
	$(GTKWAVE) results/milestone2/completion_demo_B.vcd

waves-m3: test-m3
	$(GTKWAVE) results/milestone3/war_demo_C.vcd

performance-setup:
	$(PYTHON) -m venv .tools/performance-venv
	$(PERFORMANCE_PYTHON) -m pip install --no-cache-dir -r scripts/performance-requirements.txt

performance:
	@test -x "$(PERFORMANCE_PYTHON)" || { echo "Run make performance-setup first (no sudo required)."; exit 1; }
	$(PERFORMANCE_PYTHON) -u scripts/run_performance.py --iverilog $(IVERILOG) --vvp $(VVP)

performance-plots:
	@test -x "$(PERFORMANCE_PYTHON)" || { echo "Run make performance-setup first (no sudo required)."; exit 1; }
	$(PERFORMANCE_PYTHON) scripts/run_performance.py --plot-only

clean-performance:
	rm -rf -- results/performance build/performance

clean:
	rm -rf -- build scripts/__pycache__

clean-all: clean
	rm -rf -- results
