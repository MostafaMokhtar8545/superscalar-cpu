#!/usr/bin/env python3
"""Verify the mandatory benchmark programs; performance analysis is separate."""
import argparse
import contextlib
import io
import json
from pathlib import Path
import random
import subprocess
import sys
from types import SimpleNamespace

from isa import MASK, Program, assemble, run_reference, signed
from run_tests import validate as validate_scalar
from run_milestone2 import validate as validate_ab
from run_milestone3 import validate as validate_c

ROOT = Path(__file__).resolve().parents[1]
BASE = 256
LOW_GUARD, HIGH_GUARD = 0x13579BDF, 0x2468ACE0
ARRAYS = {
    "array64": (ROOT/"programs/tests/array64.asm", 1),
    "array64_unroll2": (ROOT/"programs/benchmarks/array64_unroll2.asm", 2),
    "array64_unroll4": (ROOT/"programs/benchmarks/array64_unroll4.asm", 4),
}
BUBBLE = ROOT/"programs/benchmarks/bubble_sort_inner.asm"


def check_manual_fixture(program):
    """Check the checked-in hand-computed assertions before creating variants."""
    regs, memory, _ = run_reference(program)
    for tag, value in program.expected_regs.items():
        assert regs[tag] == value, f"Manual register expectation disagrees at tag {tag}"
    for index, value in program.expected_memory.items():
        assert memory[index] == value, f"Manual memory expectation disagrees at byte {index*4}"


def copy_with_input(source, values):
    program = Program(source.words.copy(), source.memory.copy())
    assert 1 <= len(values) <= 64
    assert all(-(1 << 31) <= value < (1 << 31) for value in values)
    # Clear the whole reusable input region, including the largest end guard.
    for index in range(BASE//4, BASE//4 + 65): program.memory[index] = 0
    for index, value in enumerate(values): program.memory[BASE//4 + index] = value & MASK
    program.memory[BASE//4 - 1] = LOW_GUARD
    program.memory[BASE//4 + len(values)] = HIGH_GUARD
    return program


def array_case(source, values, scalar, factor):
    assert len(values) == 64 and -(1 << 15) <= scalar < (1 << 15)
    program = copy_with_input(source, values)
    # All three programs intentionally have identical three-instruction setup.
    instruction = program.words[2]
    assert instruction >> 26 == 8 and (instruction >> 21) & 31 == 3 and (instruction >> 16) & 31 == 0
    program.words[2] = instruction & 0xFFFF0000 | scalar & 0xFFFF
    output = [(value + scalar) & MASK for value in values]
    program.expected_regs = {1: 512, 2: 512, 3: scalar & MASK}
    program.expected_stalls = source.expected_stalls
    program.expected_flushes = 64 // factor
    return program, output, dict(elements=64, scalar=scalar, unroll=factor,
                                 loop_iterations=64//factor, loads=64, stores=64,
                                 committed_instructions=195 + 3*(64//factor))


def bubble_case(source, values):
    program = copy_with_input(source, values)
    last = len(values)-1
    program.memory[240//4] = last
    # Independent high-level model of the lecture C loop, including change++.
    output, changes = values.copy(), 0
    for index in range(last):
        if output[index] > output[index+1]:
            output[index], output[index+1] = output[index+1], output[index]
            changes += 1
    program.expected_regs = {4: last, 5: changes, 6: last, 7: BASE + 4*last}
    return program, [value & MASK for value in output], dict(
        elements=len(values), comparisons=last, swaps=changes, loads=1+2*last, stores=2*changes)


def check_algorithm(program, output, details):
    """Host algorithm -> ISA oracle check, independently of all RTL tests."""
    program.expected_memory = {BASE//4+i: value for i, value in enumerate(output)}
    program.expected_memory[BASE//4-1] = LOW_GUARD
    program.expected_memory[BASE//4+len(output)] = HIGH_GUARD
    expected_memory = program.memory.copy()
    expected_memory[BASE//4:BASE//4+len(output)] = output
    regs, memory, trace = run_reference(program)
    assert memory == expected_memory, "ISA execution differs from high-level algorithm or changes unrelated memory"
    for tag, value in program.expected_regs.items(): assert regs[tag] == value
    assert sum(row[1] >> 26 == 10 for row in trace) == details["loads"], "Wrong number of loads"
    assert sum(row[5] for row in trace) == details["stores"], "Wrong number of stores"
    if "committed_instructions" in details:
        assert len(trace) == details["committed_instructions"], "Unrolled loop structure/count is wrong"
        assert sum(row[1] >> 26 == 12 for row in trace) == details["loop_iterations"]
    return expected_memory, len(trace)


def read_architectural_state(directory):
    regs, memory = {}, {}
    for line in (directory/"state.txt").read_text().splitlines():
        kind, *fields = line.split()
        if kind == "REG": regs[int(fields[0])] = int(fields[1], 16)
        elif kind == "MEM": memory[int(fields[0])] = int(fields[1], 16)
    assert len(regs) == 48 and len(memory) == 1024
    return [regs[i] for i in range(48)], [memory[i] for i in range(1024)]


def verify_models(program, family, case, args, expected_memory=None):
    """Reuse the full trace/state/unit/commit checks from all prior milestones."""
    _, golden_memory, trace = run_reference(program)
    expected_memory = golden_memory if expected_memory is None else expected_memory
    for model in ("scalar", "A", "B", "C"):
        with contextlib.redirect_stdout(io.StringIO()) as captured:
            try:
                if model == "scalar":
                    name = f"benchmarks/scalar/{family}/{case}"
                    validate_scalar(program, name, SimpleNamespace(vvp=args.vvp, sim=ROOT/"build/scalar.vvp"))
                    directory = ROOT/"build"/name
                elif model in {"A", "B"}:
                    name = f"benchmarks/{family}/{case}"
                    validate_ab(program, name, model, ROOT/"build"/f"superscalar_{model}.vvp", args)
                    directory = ROOT/"build/milestone2"/model/name
                else:
                    name = f"{family}/{case}"
                    validate_c(program, name, "benchmarks", ROOT/"build/ooo_C.vvp", args)
                    directory = ROOT/"build/milestone3/benchmarks"/name
            except Exception:
                print(captured.getvalue(), file=sys.stderr)
                raise
        regs, memory = read_architectural_state(directory)
        assert memory == expected_memory, f"{family}/{case}/{model}: differs from independent algorithm"
        for tag, value in program.expected_regs.items():
            assert regs[tag] == value, f"{family}/{case}/{model}: expected register {tag}"
    print(f"PASS {family:22s} {case:18s} scalar/A/B/C; {len(trace)} instructions each")
    return len(trace)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vvp", default="vvp")
    args = parser.parse_args()
    verified, checked_instructions = [], 0
    # Keep the original two course benchmark bodies in the benchmark suite too.
    for name in ("worksheet_dependencies", "worksheet_unrenamed"):
        path = ROOT/"programs/milestone2"/(name+".asm")
        program = assemble(path)
        check_manual_fixture(program)
        count = verify_models(program, name, "canonical", args)
        checked_instructions += 4*count
        verified.append(dict(benchmark=name, case="canonical", source=str(path.relative_to(ROOT)),
                             committed_instructions=count, models=["scalar","A","B","C"]))
    rng = random.Random(44704)
    extremes = [0x7FFFFFFF, -0x80000000, -1, 0, 7, -7, 0x7FFFFFFE, -0x7FFFFFFF]*8
    array_inputs = [
        ("canonical", [3*i-50 for i in range(64)], 7),
        ("zero_scalar", [3*i-50 for i in range(64)], 0),
        ("negative_scalar", [3*i-50 for i in range(64)], -7),
        ("positive_wrap", extremes, 7),
        ("negative_wrap", extremes, -7),
        ("random_min_scalar", [signed(rng.getrandbits(32)) for _ in range(64)], -32768),
    ]
    for family, (path, factor) in ARRAYS.items():
        source = assemble(path)
        check_manual_fixture(source)
        for case, values, scalar in array_inputs:
            program, output, details = array_case(source, values, scalar, factor)
            expected_memory, count = check_algorithm(program, output, details)
            assert verify_models(program, family, case, args, expected_memory) == count
            checked_instructions += 4*count
            verified.append(dict(benchmark=family, case=case, source=str(path.relative_to(ROOT)),
                                 **details, input=values, expected_output=[signed(v) for v in output],
                                 models=["scalar","A","B","C"]))
    source = assemble(BUBBLE)
    check_manual_fixture(source)
    bubble_inputs = [
        ("canonical", [7,2,9,1,5,0,-3,4]),
        ("already_sorted", [-9,-3,-1,0,2,7,9,12]),
        ("reverse_sorted", [12,9,7,2,0,-1,-3,-9]),
        ("all_equal", [5]*8),
        ("signed_extremes", [0x7FFFFFFF,-0x80000000,0,-1,0x7FFFFFFF,-0x80000000,-2,2]),
        ("single_element", [-0x80000000]),
        ("random_64", [signed(rng.getrandbits(32)) for _ in range(64)]),
    ]
    for case, values in bubble_inputs:
        program, output, details = bubble_case(source, values)
        expected_memory, count = check_algorithm(program, output, details)
        assert verify_models(program, "bubble_sort_inner", case, args, expected_memory) == count
        checked_instructions += 4*count
        verified.append(dict(benchmark="bubble_sort_inner", case=case, source=str(BUBBLE.relative_to(ROOT)),
                             **details, committed_instructions=count, input=values,
                             expected_output=[signed(v) for v in output], models=["scalar","A","B","C"]))
    destination = ROOT/"results/benchmarks"
    destination.mkdir(parents=True, exist_ok=True)
    (destination/"verification.json").write_text(json.dumps(dict(
        benchmark_families=6, cases=len(verified), correctness_runs=4*len(verified),
        instructions_checked=checked_instructions, models=["scalar","A","B","C"],
        input_seed=44704, all_passed=True,
        checks=["full instruction traces", "all architectural registers", "all data-memory words",
                "independent high-level array/bubble calculations", "guard words", "loop/load/store counts"],
        results=verified), indent=2)+"\n")
    print(f"\nPASS benchmarks: 6 families, {len(verified)} cases, {4*len(verified)} RTL runs; {checked_instructions} instructions checked.")


if __name__ == "__main__":
    try:
        main()
    except (AssertionError, ValueError, OSError, subprocess.SubprocessError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        sys.exit(1)
