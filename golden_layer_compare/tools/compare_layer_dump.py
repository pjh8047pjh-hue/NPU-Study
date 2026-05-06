#!/usr/bin/env python3
import argparse
import re
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
LAYER_COUNTS = {1: 30, 2: 20, 3: 10}


def twos_to_signed(value, bits):
    sign = 1 << (bits - 1)
    mask = (1 << bits) - 1
    value &= mask
    return value - (1 << bits) if value & sign else value


def parse_values(text, binary_width=8):
    token_pattern = rf"0b[01]+|[01]{{{binary_width}}}|[-+]?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?"
    values = []
    for token in re.findall(token_pattern, text):
        if token.startswith("0b"):
            values.append(twos_to_signed(int(token[2:], 2), binary_width))
        elif re.fullmatch(rf"[01]{{{binary_width}}}", token):
            values.append(twos_to_signed(int(token, 2), binary_width))
        elif "." in token or "e" in token.lower():
            values.append(float(token))
        else:
            values.append(int(token))
    return values


def extract_xsim_layer(text, layer, sample=None):
    sample_pattern = r"\(Sample\s+%d\s+Output Matrix" % sample if sample is not None else r"\(Sample\s+\d+\s+Output Matrix"
    pattern = (
        rf"\[Ref\]\s+Layer\s+{layer}\s+Calculation Complete!\s+"
        rf"{sample_pattern}.*?\n=+\n(.*?)\n=+"
    )
    match = re.search(pattern, text, flags=re.DOTALL)
    if not match:
        sample_text = f" sample {sample}" if sample is not None else ""
        raise ValueError(f"Could not find Layer {layer}{sample_text} block in xsim log")
    body = match.group(1)
    vectors = re.findall(r"\[(.*?)\]", body, flags=re.DOTALL)
    if not vectors:
        raise ValueError(f"Could not find Layer {layer} vector in xsim log block")
    return vectors[-1]


def load_vector(path, binary_width=8):
    return parse_values(Path(path).read_text(), binary_width=binary_width)


def parse_args():
    parser = argparse.ArgumentParser(description="Compare a target layer dump with generated golden values.")
    parser.add_argument("--layer", type=int, choices=(1, 2, 3), required=True)
    parser.add_argument("--golden", type=Path)
    parser.add_argument("--target", type=Path)
    parser.add_argument("--xsim-log", type=Path)
    parser.add_argument("--sample", type=int)
    parser.add_argument("--binary-width", type=int, default=8)
    parser.add_argument("--atol", type=float, default=0.0)
    parser.add_argument("--rtol", type=float, default=0.0)
    parser.add_argument("--show", type=int, default=10)
    return parser.parse_args()


def main():
    args = parse_args()
    golden_path = args.golden or ROOT / "dumps" / "golden" / f"layer{args.layer}_rtl_int.txt"
    expected = load_vector(golden_path, binary_width=args.binary_width)

    if args.xsim_log:
        block = extract_xsim_layer(args.xsim_log.read_text(), args.layer, sample=args.sample)
        target = parse_values(block, binary_width=args.binary_width)
    elif args.target:
        target = load_vector(args.target, binary_width=args.binary_width)
    else:
        raise SystemExit("Provide --target or --xsim-log")

    expected_count = LAYER_COUNTS[args.layer]
    if len(expected) != expected_count:
        raise SystemExit(f"{golden_path} has {len(expected)} values, expected {expected_count}")
    if len(target) != expected_count:
        raise SystemExit(f"target has {len(target)} values, expected {expected_count}")

    mismatches = []
    max_abs = 0.0
    for idx, (gold, got) in enumerate(zip(expected, target)):
        diff = got - gold
        abs_diff = abs(diff)
        max_abs = max(max_abs, abs_diff)
        tolerance = args.atol + args.rtol * abs(gold)
        if abs_diff > tolerance:
            mismatches.append((idx, gold, got, diff))

    print(f"layer={args.layer}")
    print(f"golden={golden_path}")
    if args.xsim_log:
        print(f"target={args.xsim_log}")
    else:
        print(f"target={args.target}")
    print(f"count={expected_count}")
    print(f"max_abs_diff={max_abs}")
    print(f"mismatches={len(mismatches)}")

    if mismatches:
        print("first_mismatches:")
        for idx, gold, got, diff in mismatches[: args.show]:
            print(f"  idx={idx} golden={gold} target={got} diff={diff}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
