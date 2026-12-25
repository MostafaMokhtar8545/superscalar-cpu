#!/usr/bin/env python3
"""Run RTL against the sequential oracle, directed expectations and timing checks."""
import argparse
import csv
import json
from pathlib import Path
import random
import subprocess
import sys

from isa import (INTEGER_R, OPCODES, Program, assemble, assemble_text, run_reference,
                 write_images)

ROOT = Path(__file__).resolve().parents[1]


def random_program(seed, length=120):
    rng = random.Random(seed)
    lines = [f".data {512 + 4*i} {rng.getrandbits(32)}" for i in range(16)]
    lines += ["ADDI r31, r0, 512"]
    lines += [f"ADDI r{i}, r0, {rng.randint(-100, 100)}" for i in range(1, 16)]
    for i in range(length):
        kind = rng.randrange(12)
        rd, ra, rb = (rng.randrange(16) for _ in range(3))
        if kind < 5:
            instruction = f"{rng.choice(sorted(INTEGER_R))} r{rd}, r{ra}, r{rb}"
        elif kind < 7:
            instruction = f"ADDI r{rd}, r{ra}, {rng.randint(-32768, 32767)}"
        elif kind < 9:
            instruction = f"{rng.choice(['LOAD', 'STORE'])} r{rd}, r31, {rng.randrange(16)*4}"
        else:
            target = min(length, i + rng.randint(1, 4))
            instruction = rng.choice([
                f"BEQ r{ra}, r{rb}, L{target}",
                f"BGEZ r{ra}, L{target}", f"J L{target}"])
        lines.append(f"L{i}: {instruction}")
    lines.append(f"L{length}: HALT")
    return "\n".join(lines) + "\n"


def fp_vectors(seed=447, count=160):
    rng = random.Random(seed)
    boundaries = [0, 0x80000000, 1, 0x80000001, 0x007FFFFF, 0x00800000,
                  0x00800001, 0x80800000, 0x3F000000, 0x3F800000,
                  0xBF800000, 0x3F800001, 0x7F7FFFFF, 0xFF7FFFFF]
    lines = []
    for i in range(count):
        def operand():
            if rng.random() < 0.5:
                return rng.choice(boundaries)
            return rng.getrandbits(1) << 31 | rng.randrange(255) << 23 | rng.getrandbits(23)
        a, b = operand(), operand()
        lines += [f".data {8*i} {a}", f".data {8*i+4} {b}",
                  f"FLOAD f0, r0, {8*i}", f"FLOAD f1, r0, {8*i+4}",
                  f"{rng.choice(['FADD', 'FMUL'])} f2, f0, f1",
                  f"FSTORE f2, r0, {2048+4*i}"]
    lines.append("HALT")
    return "\n".join(lines) + "\n"


def simulate(program, name, args, waves=False):
    directory = getattr(args, "output_root", ROOT / "build") / name
    directory.mkdir(parents=True, exist_ok=True)
    write_images(program, directory / "program.hex", directory / "data.hex")
    command = [args.vvp, str(args.sim), f"+PROGRAM={directory / 'program.hex'}",
               f"+DATA={directory / 'data.hex'}", f"+TRACE={directory / 'trace.txt'}",
               f"+STATE={directory / 'state.txt'}", f"+PIPELINE={directory / 'pipeline.csv'}"]
    if waves:
        command.append(f"+VCD={directory / 'waves.vcd'}")
    result = subprocess.run(command, cwd=ROOT, text=True, capture_output=True, timeout=30)
    (directory / "simulation.log").write_text(result.stdout + result.stderr)
    return directory, result


def validate(program, name, args, waves=False):
    expected_regs, expected_memory, expected_trace = run_reference(program)
    # Hand-computed assertions also check the software oracle itself.
    for index, expected in program.expected_regs.items():
        if expected_regs[index] != expected:
            raise AssertionError(f"{name}: directed expectation for register {index}: "
                                 f"oracle={expected_regs[index]:08x} expected={expected:08x}")
    for index, expected in program.expected_memory.items():
        if expected_memory[index] != expected:
            raise AssertionError(f"{name}: directed expectation for memory[{index*4}]")
    directory, result = simulate(program, name, args, waves)
    if result.returncode:
        raise AssertionError(f"{name}: simulator failed\n{result.stdout}{result.stderr}")
    observed_trace = []
    for line in (directory / "trace.txt").read_text().splitlines():
        pc, instruction, writes, dest, value, stores, address, store_value = line.split()
        writes, stores = int(writes), int(stores)
        observed_trace.append((int(pc, 16), int(instruction, 16), bool(writes),
                               int(dest) if writes else 0, int(value, 16) if writes else 0,
                               bool(stores), int(address, 16) if stores else 0,
                               int(store_value, 16) if stores else 0))
    if len(observed_trace) != len(expected_trace):
        raise AssertionError(f"{name}: retired {len(observed_trace)} instructions, expected {len(expected_trace)}")
    for i, (observed, expected) in enumerate(zip(observed_trace, expected_trace)):
        if observed != expected:
            raise AssertionError(f"{name}: retirement {i}:\nRTL {observed}\nREF {expected}")
    observed_regs, observed_memory, metrics = {}, {}, None
    for line in (directory / "state.txt").read_text().splitlines():
        kind, *fields = line.split()
        if kind == "METRICS": metrics = tuple(map(int, fields))
        elif kind == "REG": observed_regs[int(fields[0])] = int(fields[1], 16)
        elif kind == "MEM": observed_memory[int(fields[0])] = int(fields[1], 16)
    if len(observed_regs) != 48 or len(observed_memory) != 1024 or metrics is None:
        raise AssertionError(f"{name}: incomplete state dump")
    for observed, expected, kind in ((observed_regs, expected_regs, "register"),
                                     (observed_memory, expected_memory, "memory")):
        for i, value in enumerate(expected):
            if observed[i] != value:
                raise AssertionError(f"{name}: {kind}[{i}] RTL={observed[i]:08x} REF={value:08x}")
    cycles, committed, stalls, flushes = metrics
    if committed != len(expected_trace):
        raise AssertionError(f"{name}: incorrect committed counter")
    if cycles != committed + 4 + stalls + 2 * flushes:
        raise AssertionError(f"{name}: unexplained pipeline cycles: {metrics}")
    if program.expected_stalls is not None and stalls != program.expected_stalls:
        raise AssertionError(f"{name}: stalls {stalls}, expected {program.expected_stalls}")
    if program.expected_flushes is not None and flushes != program.expected_flushes:
        raise AssertionError(f"{name}: redirects {flushes}, expected {program.expected_flushes}")
    print(f"PASS {name:25s} cycles={cycles:4d} retired={committed:4d} stalls={stalls:3d} redirects={flushes:3d}")
    return dict(program=name, cycles=cycles, committed=committed, data_stalls=stalls,
                redirects=flushes, cpi=round(cycles / committed, 6), ipc=round(committed / cycles, 6))


def check_faults(args):
    cases = {
        "illegal_opcode": Program([0xFC000000, 15 << 26]),
        "misaligned_load": assemble_text("LOAD r1, r0, 2\nHALT"),
        "misaligned_store": assemble_text("STORE r0, r0, 2\nHALT"),
        "out_of_range": assemble_text("LOAD r1, r0, 4096\nHALT"),
        "invalid_fp": assemble_text(".data 0 0x7f800000\nFLOAD f0, r0, 0\nFADD f1, f0, f0\nHALT"),
        "invalid_fp_register": Program([(16 << 26) | (16 << 21), 15 << 26]),
    }
    for name, program in cases.items():
        _, result = simulate(program, "fault_" + name, args)
        if result.returncode == 0 or "Processor fault" not in result.stdout:
            raise AssertionError(f"{name}: expected a processor fault\n{result.stdout}{result.stderr}")
        print(f"PASS fault_{name}")
    return len(cases)


def check_assembler():
    conventional = assemble_text("ADDI R1, R0, 5 ; comment\nSTORE R1, 4(R0)\nLOAD R2, 4(R0)\nHALT")
    explicit = assemble_text("ADDI r1, r0, 5\nSTORE r1, r0, 4\nLOAD r2, r0, 4\nHALT")
    if conventional.words != explicit.words:
        raise AssertionError("Assembler memory syntax forms differ")
    bad = ["ADD r32, r0, r0", "FADD f16, f0, f0", "ADDI r1, r0, 32768",
           "J missing", "LOAD r1, f0, 0", "NOP r1", "x: NOP\nx: HALT",
           ".data 2 1\nHALT", "ADDI r1, r0, -32769"]
    for source in bad:
        try:
            assemble_text(source)
        except ValueError:
            continue
        raise AssertionError(f"Assembler accepted invalid source: {source}")
    print(f"PASS assembler rejects {len(bad)} malformed programs")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim", type=Path, default=ROOT / "build/scalar.vvp")
    parser.add_argument("--vvp", default="vvp")
    parser.add_argument("--program", type=Path)
    parser.add_argument("--waves", action="store_true")
    args = parser.parse_args()
    args.sim = args.sim.resolve()
    rows = []
    if args.program:
        rows.append(validate(assemble(args.program), args.program.stem, args, args.waves))
        print(f"Verified {args.program}; artifacts in build/{args.program.stem}/")
        return
    check_assembler()
    paths = sorted((ROOT / "programs/tests").glob("*.asm"))
    for path in paths:
        rows.append(validate(assemble(path), path.stem, args, args.waves))
    for seed in range(12):
        name = f"random_{seed:02d}"
        source = random_program(seed)
        directory = ROOT / "build" / name
        directory.mkdir(parents=True, exist_ok=True)
        (directory / "source.asm").write_text(source)
        rows.append(validate(assemble_text(source), name, args))
    source = fp_vectors()
    directory = ROOT / "build/fp_vectors"
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "source.asm").write_text(source)
    rows.append(validate(assemble_text(source), "fp_vectors", args))
    # Wrong-path illegal instructions must be discarded before EX.
    squashed = assemble_text("BEQ r0, r0, done\nNOP\nNOP\ndone: HALT")
    squashed.words[1] = 0xFC000000
    squashed.words[2] = (10 << 26) | (1 << 21) | 2
    rows.append(validate(squashed, "squashed_faults", args))
    fault_count = check_faults(args)
    covered = set()
    retired_total = 0
    for row in rows:
        for line in (ROOT / "build" / row["program"] / "trace.txt").read_text().splitlines():
            covered.add(int(line.split()[1], 16) >> 26)
            retired_total += 1
    if covered != set(OPCODES):
        raise AssertionError(f"Missing opcode coverage: {set(OPCODES) - covered}")
    results = ROOT / "results"
    results.mkdir(exist_ok=True)
    with (results / "milestone1.csv").open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)
    (results / "milestone1.json").write_text(json.dumps(
        dict(correctness_programs=len(rows), expected_fault_tests=fault_count,
             random_seeds=list(range(12)), fp_vector_count=160,
             covered_instructions=[OPCODES[i] for i in sorted(covered)],
             retired_instructions_checked=retired_total, results=rows), indent=2) + "\n")
    print(f"\nPASS Milestone 1: {len(rows)} correctness programs + {fault_count} fault checks; "
          "full retirement traces and architectural state matched.\n"
          "Results: results/milestone1.csv and results/milestone1.json")


if __name__ == "__main__":
    try:
        main()
    except (AssertionError, ValueError, OSError, subprocess.TimeoutExpired) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        sys.exit(1)
