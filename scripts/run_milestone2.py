#!/usr/bin/env python3
"""Verify in-order dual issue, policy-dependent completion, and final ISA state."""
import argparse
import contextlib
import csv
import io
import json
from pathlib import Path
import random
import shutil
import subprocess
import sys
from types import SimpleNamespace

from isa import OPCODES, Program, assemble, assemble_text, run_reference, write_images
from run_tests import fp_vectors, random_program, validate as validate_scalar

ROOT = Path(__file__).resolve().parents[1]
FINAL = ROOT / "results/milestone2"
DEMOS = {"completion_demo", "hazards_demo"}
LATENCIES = {"MUL": 3, "FADD": 3, "FMUL": 5, "LOAD": 2, "STORE": 2, "FLOAD": 2, "FSTORE": 2}


def mixed_program(seed, length=100):
    """Independent int/FP memory regions keep all generated FP inputs finite."""
    rng = random.Random(44700 + seed)
    source = [f".data {512+4*i} {rng.getrandbits(32)}" for i in range(16)]
    source += [f".data {1024+4*i} {rng.getrandbits(1)<<31 | rng.randrange(100,151)<<23 | rng.getrandbits(23)}" for i in range(16)]
    source += ["ADDI r31,r0,512"]
    source += [f"ADDI r{i},r0,{rng.randint(-50,50)}" for i in range(1,16)]
    source += [f"FLOAD f{i},{1024+4*i}(r0)" for i in range(8)]
    for i in range(length):
        kind = rng.randrange(10)
        rd, ra, rb = (rng.randrange(16) for _ in range(3))
        fd, fa, fb = (rng.randrange(8) for _ in range(3))
        if kind < 3:
            instruction = f"{rng.choice(['ADD','SUB','MUL','AND','OR','SLL'])} r{rd},r{ra},r{rb}"
        elif kind < 5:
            instruction = f"{rng.choice(['FADD','FMUL'])} f{fd},f{fa},f{fb}"
        elif kind == 5:
            instruction = f"{rng.choice(['LOAD','STORE'])} r{rd},{rng.randrange(16)*4}(r31)"
        elif kind == 6:
            instruction = f"{rng.choice(['FLOAD','FSTORE'])} f{fd},{1024+rng.randrange(16)*4}(r0)"
        elif kind == 7:
            target = min(length, i+rng.randint(1,4))
            instruction = f"BGEZ r{ra},M{target}"
        else:
            instruction = f"ADDI r{rd},r{ra},{rng.randint(-100,100)}"
        source.append(f"M{i}: {instruction}")
    source.append(f"M{length}: HALT")
    return "\n".join(source)+"\n"


def read_csv(path):
    with path.open() as stream:
        return list(csv.DictReader(stream))


def regression_programs():
    """Shared legal workloads; each milestone keeps its own assertions/artifacts."""
    programs = [(p.stem, assemble(p)) for p in [*sorted((ROOT/"programs/tests").glob("*.asm")),
                *sorted((ROOT/"programs/milestone2").glob("*.asm"))]]
    programs += [(f"random_{seed:02d}", assemble_text(random_program(seed))) for seed in range(12)]
    programs += [(f"mixed_{seed:02d}", assemble_text(mixed_program(seed))) for seed in range(8)]
    programs.append(("fp_vectors", assemble_text(fp_vectors())))
    squashed = assemble_text("BEQ r0,r0,done\nNOP\nNOP\ndone: HALT")
    squashed.words[1] = 0xFC000000
    squashed.words[2] = (10 << 26) | (1 << 21) | 2
    programs.append(("squashed_faults", squashed))
    return programs


def simulate(program, name, policy, sim, vvp, waves=False, output_root=None):
    directory = (output_root if output_root is not None else ROOT / "build/milestone2" / policy) / name
    directory.mkdir(parents=True, exist_ok=True)
    write_images(program, directory / "program.hex", directory / "data.hex")
    command = [vvp, str(sim), f"+PROGRAM={directory/'program.hex'}", f"+DATA={directory/'data.hex'}",
               f"+TRACE={directory/'completion.csv'}", f"+STATE={directory/'state.txt'}",
               f"+CYCLES={directory/'cycles.csv'}", f"+ISSUES={directory/'issue.csv'}"]
    if waves:
        command.append(f"+VCD={directory/'waves.vcd'}")
    result = subprocess.run(command, cwd=ROOT, text=True, capture_output=True, timeout=30)
    (directory / "simulation.log").write_text(result.stdout + result.stderr)
    return directory, result


def validate(program, name, policy, sim, args, latencies=None, export=False):
    latencies = LATENCIES if latencies is None else latencies
    expected_regs, expected_memory, expected_trace = run_reference(program)
    for index, expected in program.expected_regs.items():
        assert expected_regs[index] == expected, f"{name}: manual register assertion disagrees with oracle"
    for index, expected in program.expected_memory.items():
        assert expected_memory[index] == expected, f"{name}: manual memory assertion disagrees with oracle"
    directory, result = simulate(program, name, policy, sim, args.vvp, export,
                                 output_root=getattr(args, "output_root", None))
    assert result.returncode == 0, f"{policy}/{name}: simulator failed\n{result.stdout}{result.stderr}"
    issues, completions, cycle_rows = (read_csv(directory / filename) for filename in
                                       ("issue.csv", "completion.csv", "cycles.csv"))
    assert len(issues) == len(expected_trace) == len(completions), f"{policy}/{name}: lost/extra instructions"
    assert [int(row["sequence"]) for row in issues] == list(range(len(issues))), "Issue order changed"
    sequences = [int(row["sequence"]) for row in completions]
    assert sorted(sequences) == list(range(len(expected_trace))), "Duplicate/missing completion"
    if policy.startswith("A"):
        assert sequences == sorted(sequences), "Policy A completed out of order"
    previous_unit_release, expected_utilization = [0]*4, [0]*4
    previous_memory_completion = 0
    completion_by_sequence = {int(row["sequence"]): row for row in completions}
    covered = set()
    for index, (issue, expected) in enumerate(zip(issues, expected_trace)):
        assert (int(issue["pc"], 16), int(issue["instruction"], 16)) == expected[:2], "In-order issue PC/instruction mismatch"
        row = completion_by_sequence[index]
        writes, stores = bool(int(row["reg_write"])), bool(int(row["store"]))
        observed = (int(row["pc"], 16), int(row["instruction"], 16), writes,
                    int(row["destination"]) if writes else 0, int(row["value"], 16) if writes else 0,
                    stores, int(row["address"], 16) if stores else 0, int(row["store_value"], 16) if stores else 0)
        assert observed == expected, f"{policy}/{name}: sequence {index}\nRTL {observed}\nREF {expected}"
        op = OPCODES[expected[1] >> 26]
        covered.add(op)
        unit, issue_cycle, completion_cycle = int(issue["unit"]), int(issue["cycle"]), int(row["cycle"])
        allowed = {2} if op in {"FADD", "FMUL"} else {3} if op in {"LOAD", "STORE", "FLOAD", "FSTORE"} else {0, 1}
        assert unit in allowed and int(row["unit"]) == unit, "Incorrect functional unit"
        latency = latencies.get(op, 1)
        assert completion_cycle >= issue_cycle + latency, "Completed before execution latency elapsed"
        assert issue_cycle >= previous_unit_release[unit], "Overlapping nonpipelined unit operations"
        previous_unit_release[unit] = issue_cycle + latency
        expected_utilization[unit] += latency
        if unit == 3:
            assert issue_cycle > previous_memory_completion, "Memory operations escaped serialization"
            previous_memory_completion = completion_cycle
    observed_regs, observed_memory, metrics, utilization = {}, {}, None, None
    for line in (directory / "state.txt").read_text().splitlines():
        kind, *fields = line.split()
        if kind == "METRICS": metrics = list(map(int, fields))
        elif kind == "UTIL": utilization = list(map(int, fields))
        elif kind == "REG": observed_regs[int(fields[0])] = int(fields[1], 16)
        elif kind == "MEM": observed_memory[int(fields[0])] = int(fields[1], 16)
    assert len(observed_regs) == 48 and len(observed_memory) == 1024, "Incomplete final state"
    assert [observed_regs[i] for i in range(48)] == expected_regs, f"{policy}/{name}: final registers differ"
    assert [observed_memory[i] for i in range(1024)] == expected_memory, f"{policy}/{name}: final memory differs"
    assert metrics and metrics[1] == len(expected_trace), "Incorrect completed counter"
    assert utilization == expected_utilization, "Unit utilization counter mismatch"
    assert len(cycle_rows) == metrics[0], "Cycle table is incomplete"
    assert sum(int(row["issue1"]) >= 0 for row in cycle_rows) == metrics[2], "Dual-issue counter mismatch"
    if program.expected_flushes is not None:
        assert metrics[10] == program.expected_flushes, "Incorrect taken-branch count"
    if name == "dual_integer":
        assert metrics[2] >= 3, "Independent integer instructions did not issue in pairs"
    if name == "pair_war":
        assert metrics[8] > 0 and any(int(row["pair_war"]) and int(row["issue1"]) >= 0 for row in cycle_rows), "WAR capture path not exercised"
    if name == "pair_raw": assert metrics[7] > 0, "Pair RAW detection not exercised"
    if name == "pair_waw": assert metrics[9] > 0, "Pair WAW detection not exercised"
    if name in {"fp_conflict", "lsu_conflict"} or (name == "integer_conflict" and latencies.get("MUL", 1) > 1):
        assert metrics[5] > 0, "Resource conflict did not cause a stall"
    if name == "outstanding_waw": assert metrics[4] > 0, "Outstanding WAW interlock not exercised"
    out_of_order = sequences != sorted(sequences)
    if name == "completion_demo" and policy == "B":
        assert out_of_order, "Policy B did not demonstrate out-of-order completion"
    keys = ["cycles", "completed", "dual_issue_cycles", "raw_stall_cycles", "waw_stall_cycles",
            "resource_stall_cycles", "control_wait_cycles", "pair_raw_cycles", "pair_war_cycles",
            "pair_waw_cycles", "redirects"]
    row = dict(program=name, policy=policy, **dict(zip(keys, metrics)),
               cpi=round(metrics[0]/metrics[1], 6), ipc=round(metrics[1]/metrics[0], 6),
               out_of_order_completion=out_of_order)
    for unit, count in zip(("int0", "int1", "fp", "lsu"), utilization):
        row[f"{unit}_busy_cycles"] = count
        row[f"{unit}_utilization"] = round(count/metrics[0], 6)
    if export:
        for source, suffix in (("waves.vcd", ".vcd"), ("cycles.csv", ".cycles.csv"),
                               ("completion.csv", ".completion.csv"), ("issue.csv", ".issue.csv")):
            shutil.copyfile(directory/source, FINAL / f"{name}_{policy}{suffix}")
    print(f"PASS {policy:9s} {name:24s} cycles={metrics[0]:4d} completed={metrics[1]:4d} dual={metrics[2]:3d} ooo={out_of_order}")
    return row, covered


def negative_tests(policy, sim, args):
    cases = {
        "illegal": Program([0xFC000000, 15 << 26]),
        "illegal_second": Program([0, 0xFC000000, 15 << 26]),
        "load_alignment": assemble_text("LOAD r1, r0, 2\nHALT"),
        "store_alignment": assemble_text("STORE r0, r0, 2\nHALT"),
        "address_range": assemble_text("LOAD r1, r0, 4096\nHALT"),
        "fp_input": assemble_text(".data 0 0x7f800000\nFLOAD f0,r0,0\nFADD f1,f0,f0\nHALT"),
        "fp_register": Program([(16 << 26) | (16 << 21), 15 << 26]),
    }
    for name, program in cases.items():
        _, result = simulate(program, "fault_"+name, policy, sim, args.vvp)
        assert result.returncode != 0 and "Processor fault" in result.stdout, f"{policy}/{name}: expected CPU fault"
    return len(cases)


def compile_variant(args, name, policy, values):
    sim = ROOT / "build" / f"superscalar_{name}.vvp"
    command = [args.iverilog, "-g2012", "-Wall", "-Wno-timescale", "-Wno-sensitivity-entire-array",
               "-I", "rtl", "-s", "tb_superscalar", f"-Ptb_superscalar.POLICY={policy}"]
    command += [f"-Ptb_superscalar.{key}={value}" for key, value in values.items()]
    command += ["-o", str(sim), *map(str, sorted((ROOT/"rtl").glob("*.v"))), "tb/tb_superscalar.v"]
    subprocess.run(command, cwd=ROOT, check=True, capture_output=True, text=True)
    return sim


def export_tables():
    text = ["# Milestone 2 measured execution tables", "",
            "Generated by `make test-m2`. Sequence labels I0, I1, ... include all instructions",
            "in dynamic issue order. The same numbering is used in issue and completion CSVs.",
            "FU columns show occupied execution cycles; completion is architectural write-back.",
            "An entry may finish execution before its completion in policy A. A dash means idle.", ""]
    for name in sorted(DEMOS):
        for policy in ("A", "B"):
            text += [f"## {name}: policy {policy}", "",
                     f"[Program](../../programs/milestone2/{name}.asm) | [Waveform]({name}_{policy}.vcd) | "
                     f"[Cycle CSV]({name}_{policy}.cycles.csv) | [Completions]({name}_{policy}.completion.csv)", "",
                     "| Cycle | Issue | INT0 | INT1 | FP | LSU | Complete | Head blocked by |",
                     "| ---: | --- | --- | --- | --- | --- | --- | --- |"]
            def label(value):
                return "-" if int(value) < 0 else "I"+value
            for row in read_csv(FINAL/f"{name}_{policy}.cycles.csv"):
                issue = ", ".join(label(row[k]) for k in ("issue0", "issue1") if int(row[k]) >= 0) or "-"
                complete = ", ".join(label(row[k]) for k in ("complete0", "complete1") if int(row[k]) >= 0) or "-"
                blocked = ", ".join(k.upper() for k in ("raw", "waw", "resource", "control") if int(row[k])) or "-"
                text.append("| " + " | ".join([row["cycle"], issue, *[label(row[k]) for k in ("int0", "int1", "fp", "lsu")], complete, blocked]) + " |")
            text.append("")
    (FINAL/"execution_tables.md").write_text("\n".join(text))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vvp", default="vvp")
    parser.add_argument("--iverilog", default="iverilog")
    args = parser.parse_args()
    FINAL.mkdir(parents=True, exist_ok=True)
    programs = regression_programs()
    rows, coverage, baselines = [], set(), {}
    scalar_args = SimpleNamespace(vvp=args.vvp, sim=ROOT/"build/scalar.vvp")
    for name, program in programs:
        if name.startswith(("random_", "mixed_")):
            directory = ROOT/"build/milestone2/generated"
            directory.mkdir(parents=True, exist_ok=True)
            source = mixed_program(int(name[-2:])) if name.startswith("mixed_") else random_program(int(name[-2:]))
            (directory/f"{name}.asm").write_text(source)
        with contextlib.redirect_stdout(io.StringIO()):
            baseline = validate_scalar(program, f"milestone2/scalar/{name}", scalar_args)
        baselines[name] = baseline["cycles"]
    faults = 0
    for policy in ("A", "B"):
        sim = ROOT/"build"/f"superscalar_{policy}.vvp"
        for name, program in programs:
            row, covered = validate(program, name, policy, sim, args, export=name in DEMOS)
            row["scalar_cycles"] = baselines[name]
            row["speedup_over_scalar"] = round(baselines[name]/row["cycles"], 6)
            rows.append(row)
            coverage |= covered
        faults += negative_tests(policy, sim, args)
    assert coverage == set(OPCODES.values()), "Not all ISA instructions covered"
    a = next(row for row in rows if row["program"] == "completion_demo" and row["policy"] == "A")
    b = next(row for row in rows if row["program"] == "completion_demo" and row["policy"] == "B")
    assert b["cycles"] < a["cycles"], "Completion demo did not distinguish A/B timing"
    # Test the configurable timer boundary at latency=1, and a slower unequal mix.
    variants = [("A_uniform", 0, dict(MUL_LATENCY=1,FADD_LATENCY=1,FMUL_LATENCY=1,LSU_LATENCY=1)),
                ("B_uniform", 1, dict(MUL_LATENCY=1,FADD_LATENCY=1,FMUL_LATENCY=1,LSU_LATENCY=1)),
                ("B_long", 1, dict(MUL_LATENCY=4,FADD_LATENCY=2,FMUL_LATENCY=6,LSU_LATENCY=3)),
                ("A_small", 0, dict(MUL_LATENCY=3,FADD_LATENCY=3,FMUL_LATENCY=5,LSU_LATENCY=2,QUEUE_DEPTH=2,SLOTS=2)),
                ("B_small", 1, dict(MUL_LATENCY=3,FADD_LATENCY=3,FMUL_LATENCY=5,LSU_LATENCY=2,QUEUE_DEPTH=2,SLOTS=2))]
    variant_count = 0
    for name, policy, values in variants:
        sim = compile_variant(args, name, policy, values)
        latencies = {"MUL":values["MUL_LATENCY"], "FADD":values["FADD_LATENCY"], "FMUL":values["FMUL_LATENCY"],
                     **{op:values["LSU_LATENCY"] for op in ("LOAD","STORE","FLOAD","FSTORE")}}
        for test_name in ("hazards_demo", "fp_dependencies", "integer_conflict", "branch_second", "fp_vectors"):
            program = dict(programs)[test_name]
            validate(program, test_name, name, sim, args, latencies)
            variant_count += 1
    with (FINAL/"summary.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader(); writer.writerows(rows)
    (FINAL/"verification.json").write_text(json.dumps(dict(
        correctness_runs=len(rows), programs_per_policy=len(programs), expected_fault_runs=faults,
        latency_variant_runs=variant_count, opcode_coverage=sorted(coverage),
        completed_instructions_checked=sum(row["completed"] for row in rows),
        default_latencies=LATENCIES, integer_random_seeds=list(range(12)),
        mixed_random_seeds=list(range(8)), fp_vector_count=160,
        configurations=[dict(name=name, policy=policy, parameters=values) for name, policy, values in variants]
        ), indent=2)+"\n")
    export_tables()
    print(f"\nPASS Milestone 2: {len(rows)} A/B runs, {faults} expected faults, {variant_count} latency variants.")
    print("Required waveforms and measured tables exported to results/milestone2/.")


if __name__ == "__main__":
    try:
        main()
    except (AssertionError, ValueError, OSError, subprocess.SubprocessError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        sys.exit(1)
