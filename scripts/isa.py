"""Assembler and sequential ISA oracle. No pipeline timing is modeled here."""
from dataclasses import dataclass, field
from fractions import Fraction
from pathlib import Path
import re
import struct

WORDS = 1024
MASK = 0xFFFFFFFF
OPCODES = dict(enumerate((
    "NOP", "ADD", "SUB", "AND", "OR", "SLL", "SRL", "SRA", "ADDI", "MUL",
    "LOAD", "STORE", "BEQ", "BGEZ", "J", "HALT", "FADD", "FMUL", "FLOAD", "FSTORE")))
ENCODINGS = {name: op for op, name in OPCODES.items()}
INTEGER_R = {"ADD", "SUB", "AND", "OR", "SLL", "SRL", "SRA", "MUL"}


def signed(value, bits=32):
    return value - (1 << bits) if value & (1 << (bits - 1)) else value


def fp_fraction(bits):
    exponent = (bits >> 23) & 255
    if exponent == 255:
        raise ValueError("FP NaN/Infinity inputs are outside this ISA subset")
    if exponent == 0:
        return Fraction(0)
    significand = (1 << 23) | (bits & 0x7FFFFF)
    power = exponent - 150
    value = Fraction(significand << power) if power >= 0 else Fraction(significand, 1 << -power)
    return -value if bits >> 31 else value


def fp_pack(value):
    """Quantize an exact rational independently of the RTL implementation."""
    if not value:
        return 0
    sign = 0x80000000 if value < 0 else 0
    value = abs(value)
    exponent = value.numerator.bit_length() - value.denominator.bit_length()
    power = Fraction(1 << exponent) if exponent >= 0 else Fraction(1, 1 << -exponent)
    if value < power:
        exponent -= 1
    if exponent < -126:
        return 0
    if exponent > 127:
        return sign | 0x7F7FFFFF
    scaled = value * (1 << (23 - exponent)) if exponent <= 23 else value / (1 << (exponent - 23))
    significand = scaled.numerator // scaled.denominator
    return sign | ((exponent + 127) << 23) | (significand & 0x7FFFFF)


@dataclass
class Program:
    words: list[int]
    memory: list[int] = field(default_factory=lambda: [0] * WORDS)
    expected_regs: dict[int, int] = field(default_factory=dict)
    expected_memory: dict[int, int] = field(default_factory=dict)
    expected_stalls: int | None = None
    expected_flushes: int | None = None


def register(token, fp=False):
    match = re.fullmatch(r"([rf])(\d+)", token.lower())
    if not match or match[1] != ("f" if fp else "r"):
        raise ValueError(f"Expected {'FP' if fp else 'integer'} register: {token}")
    index = int(match[2])
    if index >= (16 if fp else 32):
        raise ValueError(f"Register out of range: {token}")
    return index


def immediate(token, bits):
    value = int(token, 0)
    if not -(1 << (bits - 1)) <= value < (1 << (bits - 1)):
        raise ValueError(f"Signed {bits}-bit immediate out of range: {token}")
    return value & ((1 << bits) - 1)


def number(token):
    value = int(token, 0)
    if not -(1 << 31) <= value <= MASK:
        raise ValueError(f"32-bit value out of range: {token}")
    return value & MASK


def memory_index(token):
    address = int(token, 0)
    if address % 4 or not 0 <= address < 4 * WORDS:
        raise ValueError(f"Invalid word address: {token}")
    return address // 4


def assemble_text(text):
    labels, instructions, directives = {}, [], []
    for line_no, original in enumerate(text.splitlines(), 1):
        line = re.split(r"[#;]", original, maxsplit=1)[0].strip()
        if not line:
            continue
        if ":" in line:
            label, line = line.split(":", 1)
            label, line = label.strip(), line.strip()
            if not re.fullmatch(r"[A-Za-z_]\w*", label) or label in labels:
                raise ValueError(f"Line {line_no}: invalid/duplicate label {label}")
            labels[label] = len(instructions) * 4
        if not line:
            continue
        # Accept both LOAD r1, r2, 4 and the conventional LOAD r1, 4(r2).
        line = re.sub(r"([^\s,()]+)\s*\(\s*([rR]\d+)\s*\)", r"\2, \1", line)
        tokens = line.replace(",", " ").split()
        if tokens[0].startswith("."):
            directives.append((line_no, tokens))
        else:
            instructions.append((line_no, tokens))
    if not instructions or len(instructions) > WORDS:
        raise ValueError("Program must contain 1..1024 instructions")
    words = []
    for index, (line_no, tokens) in enumerate(instructions):
        name, args = tokens[0].upper(), tokens[1:]
        try:
            op = ENCODINGS[name]
            word = op << 26
            arity = (0 if name in {"NOP", "HALT"} else
                     1 if name == "J" else 2 if name == "BGEZ" else 3)
            if len(args) != arity:
                raise ValueError(f"{name} takes {arity} operands")
            def target(token, bits):
                offset = (labels[token] - (4 * index + 4)) // 4 if token in labels else int(token, 0)
                return immediate(str(offset), bits)
            if name in INTEGER_R or name in {"FADD", "FMUL"}:
                fp = name.startswith("F")
                rd, ra, rb = (register(arg, fp) for arg in args)
                word |= rd << 21 | ra << 16 | rb << 11
            elif name in {"ADDI", "LOAD", "STORE", "FLOAD", "FSTORE"}:
                word |= register(args[0], name.startswith("F")) << 21
                word |= register(args[1]) << 16 | immediate(args[2], 16)
            elif name == "BEQ":
                word |= register(args[0]) << 21 | register(args[1]) << 16 | target(args[2], 16)
            elif name == "BGEZ":
                word |= register(args[0]) << 21 | target(args[1], 16)
            elif name == "J":
                word |= target(args[0], 26)
            words.append(word)
        except (KeyError, ValueError) as exc:
            raise ValueError(f"Line {line_no}: {' '.join(tokens)}: {exc}") from exc
    program = Program(words)
    for line_no, tokens in directives:
        try:
            command, *args = tokens
            if command in {".data", ".float"} and len(args) == 2:
                value = number(args[1]) if command == ".data" else struct.unpack(
                    ">I", struct.pack(">f", float(args[1])))[0]
                program.memory[memory_index(args[0])] = value
            elif command == ".expect" and len(args) == 2:
                fp = args[0].lower().startswith("f")
                program.expected_regs[register(args[0], fp) + (32 if fp else 0)] = number(args[1])
            elif command == ".expect_mem" and len(args) == 2:
                program.expected_memory[memory_index(args[0])] = number(args[1])
            elif command in {".expect_stalls", ".expect_flushes"} and len(args) == 1:
                value = int(args[0], 0)
                if value < 0:
                    raise ValueError("Negative event count")
                setattr(program, "expected_stalls" if command == ".expect_stalls" else "expected_flushes", value)
            else:
                raise ValueError("Unknown directive or wrong operand count")
        except ValueError as exc:
            raise ValueError(f"Line {line_no}: {exc}") from exc
    return program


def assemble(path):
    return assemble_text(Path(path).read_text())


def write_images(program, instruction_path, data_path):
    padded = program.words + [0] * (WORDS - len(program.words))
    Path(instruction_path).write_text("".join(f"{word:08x}\n" for word in padded))
    Path(data_path).write_text("".join(f"{word:08x}\n" for word in program.memory))


def run_reference(program, limit=20000):
    regs, memory, trace, pc = [0] * 48, program.memory.copy(), [], 0
    for _ in range(limit):
        if pc % 4 or not 0 <= pc // 4 < len(program.words):
            raise ValueError(f"PC outside program: {pc:#x}")
        instruction = program.words[pc // 4]
        op = OPCODES.get(instruction >> 26)
        rd, ra, rb = (instruction >> 21) & 31, (instruction >> 16) & 31, (instruction >> 11) & 31
        imm = signed(instruction & 0xFFFF, 16)
        a, b = regs[ra], regs[rb]
        next_pc, dest, value, store, address, store_value = pc + 4, None, 0, False, 0, 0
        if op in INTEGER_R:
            dest = rd
            if op == "ADD": value = a + b
            elif op == "SUB": value = a - b
            elif op == "AND": value = a & b
            elif op == "OR": value = a | b
            elif op == "SLL": value = a << (b & 31)
            elif op == "SRL": value = a >> (b & 31)
            elif op == "SRA": value = signed(a) >> (b & 31)
            elif op == "MUL": value = a * b
        elif op == "ADDI":
            dest, value = rd, a + imm
        elif op in {"LOAD", "STORE", "FLOAD", "FSTORE"}:
            address = (a + imm) & MASK
            if address % 4 or address >= 4 * WORDS:
                raise ValueError(f"Invalid data address {address:#x}")
            tag = rd + (32 if op.startswith("F") else 0)
            if tag >= 48:
                raise ValueError("Invalid FP register")
            if op in {"LOAD", "FLOAD"}:
                dest, value = tag, memory[address // 4]
            else:
                store, store_value = True, regs[tag]
                memory[address // 4] = store_value
        elif op == "BEQ":
            if regs[rd] == regs[ra]: next_pc += imm * 4
        elif op == "BGEZ":
            if signed(regs[rd]) >= 0: next_pc += imm * 4
        elif op == "J":
            next_pc += signed(instruction & 0x3FFFFFF, 26) * 4
        elif op in {"FADD", "FMUL"}:
            if max(rd, ra, rb) >= 16:
                raise ValueError("Invalid FP register")
            fa, fb = fp_fraction(regs[32 + ra]), fp_fraction(regs[32 + rb])
            dest = rd + 32
            value = fp_pack(fa + fb if op == "FADD" else fa * fb)
        elif op not in {"NOP", "HALT"}:
            raise ValueError(f"Illegal instruction: {instruction:08x}")
        value &= MASK
        writes = dest is not None and dest != 0
        if writes:
            regs[dest] = value
        trace.append((pc, instruction, writes, dest if writes else 0, value if writes else 0,
                      store, address if store else 0, store_value if store else 0))
        if op == "HALT":
            return regs, memory, trace
        pc = next_pc & MASK
    raise ValueError("Reference execution exceeded instruction limit")
