#!/usr/bin/env python3
"""Rebuild, verify and measure the policy comparison and controlled ROB sweep."""
import argparse
import contextlib
import csv
import hashlib
import io
import json
from pathlib import Path
import platform
import shutil
import subprocess
import sys
from types import SimpleNamespace

from isa import assemble, run_reference, signed
from run_benchmarks import (ARRAYS, BASE, BUBBLE, array_case, bubble_case,
                            check_algorithm, check_manual_fixture)
from run_tests import validate as validate_scalar
from run_milestone2 import validate as validate_ab
from run_milestone3 import validate as validate_c

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build/performance"
OUTPUT = ROOT / "results/performance"
IDLE = ["idle_data_cycles", "idle_unit_resource_cycles", "idle_capacity_cycles",
        "idle_conditional_recovery_cycles", "idle_jump_recovery_cycles",
        "idle_control_cycles", "idle_drain_cycles", "idle_frontend_cycles"]
UNITS = ("int0", "int1", "fp", "lsu")
MANDATORY = ("worksheet_dependencies", "worksheet_unrenamed", "bubble_sort_inner",
             "array64", "array64_unroll2", "array64_unroll4")
DEFAULT_LATENCIES = dict(MUL_LATENCY=3, FADD_LATENCY=3, FMUL_LATENCY=5, LSU_LATENCY=2)


def executable(value):
    path = shutil.which(value)
    if path is None:
        raise ValueError(f"Executable not found: {value}")
    # Keep the wrapper's symlink path: its relative support paths are meaningful.
    return str(Path(path).absolute())


def workloads():
    programs, sources = {}, {}
    for name in MANDATORY[:2]:
        sources[name] = ROOT / "programs/milestone2" / (name + ".asm")
        programs[name] = assemble(sources[name])
        check_manual_fixture(programs[name])
    sources["bubble_sort_inner"] = BUBBLE
    source = assemble(BUBBLE)
    check_manual_fixture(source)
    values = [signed(value) for value in source.memory[BASE//4:BASE//4 + source.memory[240//4] + 1]]
    program, output, details = bubble_case(source, values)
    check_algorithm(program, output, details)
    programs["bubble_sort_inner"] = program
    for name, (path, factor) in ARRAYS.items():
        source = assemble(path)
        check_manual_fixture(source)
        values = [signed(value) for value in source.memory[BASE//4:BASE//4+64]]
        program, output, details = array_case(source, values, 7, factor)
        check_algorithm(program, output, details)
        programs[name], sources[name] = program, path
    for name in ("ready_bypass", "reclaim"):
        sources[name] = ROOT / "programs/milestone3" / (name + ".asm")
        programs[name] = assemble(sources[name])
        check_manual_fixture(programs[name])
    return programs, sources


def configurations():
    base = dict(QUEUE_DEPTH=8, ROB_SIZE=16, PHYS_REGS=64, SLOTS=8, **DEFAULT_LATENCIES)
    configs = [dict(name=p, policy=p, experiment="policy_comparison", parameters=base.copy())
               for p in ("scalar", "A", "B", "C")]
    configs[0]["parameters"] = dict(QUEUE_DEPTH=0, ROB_SIZE=0, PHYS_REGS=0, SLOTS=0,
                                    MUL_LATENCY=1, FADD_LATENCY=1, FMUL_LATENCY=1, LSU_LATENCY=1)
    for size in (4, 8, 16, 32):
        configs.append(dict(name=f"C_rob{size}", policy="C", experiment="rob_sweep",
                            parameters=dict(base, ROB_SIZE=size, PHYS_REGS=96)))
    for p in ("A", "B", "C"):
        parameters = dict(base, MUL_LATENCY=1, FADD_LATENCY=1, FMUL_LATENCY=1, LSU_LATENCY=1)
        configs.append(dict(name=f"{p}_uniform", policy=p, experiment="latency_control", parameters=parameters))
    return configs


def compile_model(config, compiler):
    policy = config["policy"]
    top = "tb_scalar" if policy == "scalar" else "tb_ooo" if policy == "C" else "tb_superscalar"
    sim = BUILD / "bin" / (config["name"] + ".vvp")
    sim.parent.mkdir(parents=True, exist_ok=True)
    command = [compiler, "-g2012", "-Wall", "-Wno-timescale", "-Wno-sensitivity-entire-array",
               "-DPERFORMANCE", "-I", "rtl", "-I", "tb", "-s", top]
    if policy != "scalar":
        keys = ("QUEUE_DEPTH", "ROB_SIZE", "PHYS_REGS") if policy == "C" else ("QUEUE_DEPTH", "SLOTS")
        for key in (*keys, *DEFAULT_LATENCIES):
            command.append(f"-P{top}.{key}={config['parameters'][key]}")
        if policy != "C": command.append(f"-P{top}.POLICY={0 if policy == 'A' else 1}")
    command += ["-o", str(sim), *map(str, sorted((ROOT/"rtl").glob("*.v"))),
                str(ROOT/"tb"/(top+".v")), str(ROOT/"tb/performance_monitor.v")]
    result = subprocess.run(command, cwd=ROOT, text=True, capture_output=True)
    (BUILD/"bin"/(config["name"]+".compile.log")).write_text(result.stdout+result.stderr)
    if result.returncode or result.stderr.strip():
        raise ValueError(f"Compile failed or warned for {config['name']}:\n{result.stdout}{result.stderr}")
    return sim


def expected_redirects(trace):
    regs, conditional, jumps = [0]*48, 0, 0
    for _, instruction, write, destination, value, *_ in trace:
        op = instruction >> 26
        a, b = (instruction >> 21) & 31, (instruction >> 16) & 31
        conditional += int((op == 12 and regs[a] == regs[b]) or (op == 13 and signed(regs[a]) >= 0))
        jumps += int(op == 14)
        if write: regs[destination] = value
    return conditional, jumps


def validate_observations(program, config, directory, result):
    with (directory/"state.txt.performance.csv").open() as stream:
        metrics = {row["metric"]: int(row["value"]) for row in csv.DictReader(stream)}
    _, _, trace = run_reference(program)
    cycles, committed = metrics["cycles"], metrics["committed"]
    assert cycles == metrics["core_cycles"] == result["cycles"], "Independent clock count differs"
    assert committed == len(trace) == metrics["issued"], "Issue/commit count differs"
    assert metrics["issue_cycles"] + sum(metrics[key] for key in IDLE) == cycles, "Idle attribution does not partition cycles"
    assert metrics["single_issue_cycles"] + metrics["dual_issue_cycles"] == metrics["issue_cycles"]
    assert metrics["single_issue_cycles"] + 2*metrics["dual_issue_cycles"] == committed
    conditional, jumps = expected_redirects(trace)
    assert (conditional, jumps) == (metrics["branch_mispredictions"], metrics["jump_redirects"]), "Redirect classification differs"
    assert conditional + jumps == result["redirects"]
    if config["policy"] == "scalar":
        opcodes = [row[1] >> 26 for row in trace]
        expected_busy = [sum(op not in (16, 17) for op in opcodes), 0,
                         sum(op in (16, 17) for op in opcodes), sum(op in (10, 11, 18, 19) for op in opcodes)]
        assert metrics["idle_data_cycles"] == result["data_stalls"]
        assert metrics["idle_conditional_recovery_cycles"] == 2*conditional
        assert metrics["idle_jump_recovery_cycles"] == 2*jumps
    else:
        lines = (directory/"state.txt").read_text().splitlines()
        expected_busy = next(list(map(int, line.split()[1:])) for line in lines if line.startswith("UTIL "))
    assert [metrics[u+"_busy_cycles"] for u in UNITS] == expected_busy, "Independent unit occupancy differs"
    assert all(0 <= count <= cycles for count in expected_busy)
    row = dict(benchmark=directory.name, experiment=config["experiment"], configuration=config["name"],
               policy=config["policy"], cycles=cycles, committed=committed,
               cpi=cycles/committed, ipc=committed/cycles,
               data_stall_cycles=metrics["idle_data_cycles"],
               resource_stall_cycles=metrics["idle_unit_resource_cycles"]+metrics["idle_capacity_cycles"],
               branch_misprediction_stall_cycles=metrics["idle_conditional_recovery_cycles"],
               jump_recovery_cycles=metrics["idle_jump_recovery_cycles"],
               **{key: value for key, value in metrics.items() if key not in ("cycles", "core_cycles", "committed")})
    row.update({unit+"_utilization": metrics[unit+"_busy_cycles"]/cycles for unit in UNITS})
    row.update({key.lower(): value for key, value in config["parameters"].items()})
    return row


def run_one(program, name, config, sim, vvp):
    directory = BUILD/"runs"/config["name"]
    args = SimpleNamespace(vvp=vvp, sim=sim, output_root=directory)
    parameters = config["parameters"]
    latencies = {"MUL":parameters["MUL_LATENCY"], "FADD":parameters["FADD_LATENCY"], "FMUL":parameters["FMUL_LATENCY"],
                 **{op:parameters["LSU_LATENCY"] for op in ("LOAD", "STORE", "FLOAD", "FSTORE")}}
    with contextlib.redirect_stdout(io.StringIO()) as captured:
        try:
            if config["policy"] == "scalar": result = validate_scalar(program, name, args)
            elif config["policy"] == "C": result, _ = validate_c(program, name, config["name"], sim, args, latencies)
            else: result, _ = validate_ab(program, name, config["policy"], sim, args, latencies)
        except Exception:
            print(captured.getvalue(), file=sys.stderr)
            raise
    row = validate_observations(program, config, directory/name, result)
    print(f"PASS {config['name']:12s} {name:24s} cycles={row['cycles']:5d} IPC={row['ipc']:.3f}", flush=True)
    return row


def source_hashes(sources):
    paths = {ROOT/"Makefile", ROOT/"scripts/performance-requirements.txt", *sources.values()}
    for directory, patterns in (("rtl", ("*.v", "*.vh")), ("tb", ("*.v", "*.vh")), ("scripts", ("*.py",))):
        for pattern in patterns: paths.update((ROOT/directory).glob(pattern))
    return {str(p.relative_to(ROOT)): hashlib.sha256(p.read_bytes()).hexdigest() for p in sorted(paths) if p.exists()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iverilog", default="iverilog")
    parser.add_argument("--vvp", default="vvp")
    parser.add_argument("--plot-only", action="store_true", help="Rebuild tables/charts from saved measurements without simulations")
    args = parser.parse_args()
    try:
        from plot_performance import generate
    except ImportError as exc:
        raise ValueError("Plot dependencies are missing. Run make performance-setup first.") from exc
    if args.plot_only:
        generate(OUTPUT)
        return
    compiler, vvp = executable(args.iverilog), executable(args.vvp)
    programs, sources = workloads()
    rows, configs = [], configurations()
    for config in configs:
        sim = compile_model(config, compiler)
        names = MANDATORY if config["experiment"] != "rob_sweep" else (*MANDATORY, "ready_bypass", "reclaim")
        for name in names: rows.append(run_one(programs[name], name, config, sim, vvp))
    baselines = {r["benchmark"]:r["cycles"] for r in rows if r["policy"] == "scalar"}
    sweep_baselines = {r["benchmark"]:r["cycles"] for r in rows if r["configuration"] == "C_rob4"}
    for row in rows:
        baseline = baselines.get(row["benchmark"])
        row["scalar_cycles"] = baseline if baseline is not None else ""
        row["speedup_over_scalar"] = baseline/row["cycles"] if baseline is not None else ""
        row["speedup_over_rob4"] = sweep_baselines[row["benchmark"]]/row["cycles"] if row["experiment"] == "rob_sweep" else ""
        row["source"] = str(sources[row["benchmark"]].relative_to(ROOT))
    assert len(rows) == 74 and len({(r["configuration"], r["benchmark"]) for r in rows}) == 74
    OUTPUT.mkdir(parents=True, exist_ok=True)
    import matplotlib
    payload = dict(schema_version=1, correctness_checked=True, simulation_runs=len(rows),
                   python=platform.python_version(), matplotlib=matplotlib.__version__,
                   configurations=configs, source_sha256=source_hashes(sources), measurements=rows)
    temporary = OUTPUT/"measurements.json.tmp"
    temporary.write_text(json.dumps(payload, indent=2, sort_keys=True)+"\n")
    temporary.replace(OUTPUT/"measurements.json")
    generate(OUTPUT)
    print(f"\nPASS: {len(rows)} verified performance runs; report: results/performance/report.md")


if __name__ == "__main__":
    try:
        main()
    except (AssertionError, ValueError, OSError, subprocess.SubprocessError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        sys.exit(1)
