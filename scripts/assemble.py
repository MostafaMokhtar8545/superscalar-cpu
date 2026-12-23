#!/usr/bin/env python3
"""Assemble a program into padded instruction and data memory images."""
import argparse
from pathlib import Path
from isa import assemble, write_images

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--output", type=Path, default=Path("build/program"))
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    write_images(assemble(args.source), str(args.output) + ".hex", str(args.output) + ".data.hex")
    print(f"Wrote {args.output}.hex and {args.output}.data.hex")
