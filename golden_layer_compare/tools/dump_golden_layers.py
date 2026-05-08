#!/usr/bin/env python3
import argparse
import csv
import gzip
import json
import pickle
import re
import warnings
from pathlib import Path

import numpy as np


ROOT = Path(__file__).resolve().parents[1]
DATA_WIDTH = 8
INPUT_INT_WIDTH = 1
WEIGHT_INT_WIDTH = 4
SIGMOID_SIZE = 10
LAYER_NEURONS = (30, 20, 10)
LAYER_CHOICES = tuple(range(1, len(LAYER_NEURONS) + 1))


def sigmoid(x):
    return 1.0 / (1.0 + np.exp(-x))


def twos_to_signed(value, bits):
    sign = 1 << (bits - 1)
    mask = (1 << bits) - 1
    value &= mask
    return value - (1 << bits) if value & sign else value


def signed_to_unsigned(value, bits):
    return value & ((1 << bits) - 1)


def dto_uint(value, bits, frac_bits):
    if value >= 0:
        raw = int(value * (2**frac_bits))
    else:
        raw = int((-value) * (2**frac_bits))
        raw = 0 if raw == 0 else (2**bits) - raw
    return raw & ((1 << bits) - 1)


def sat_add16(a, b):
    total = a + b
    if a >= 0 and b >= 0 and total > 32767:
        return 32767
    if a < 0 and b < 0 and total < -32768:
        return -32768
    return twos_to_signed(total, 16)


def parse_numeric_text(path):
    text = Path(path).read_text()
    numbers = re.findall(r"[-+]?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?", text)
    return [float(number) for number in numbers]


def load_input_csv(path):
    values = parse_numeric_text(path)
    if len(values) != 784:
        raise ValueError(f"{path} has {len(values)} values, expected 784")
    return np.asarray(values, dtype=np.float64)


def load_input_bin(path):
    values = []
    for token in Path(path).read_text().split():
        if re.fullmatch(r"[01]+", token):
            values.append(twos_to_signed(int(token, 2), DATA_WIDTH))
        else:
            values.append(twos_to_signed(int(token), DATA_WIDTH))
    if len(values) < 784:
        raise ValueError(f"{path} has {len(values)} values, expected at least 784")
    return np.asarray(values[:784], dtype=np.int64)


def load_input_mnist(path, index):
    with gzip.open(path, "rb") as handle:
        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            try:
                _train, _valid, test = pickle.load(handle, encoding="latin1")
            except TypeError:
                _train, _valid, test = pickle.load(handle)
    image = np.reshape(test[0][index], (784,))
    return np.asarray(image, dtype=np.float64), int(test[1][index])


def load_weights(path):
    data = json.loads(Path(path).read_text())
    weights = [np.asarray(layer, dtype=np.float64) for layer in data["weights"]]
    biases = [np.asarray(layer, dtype=np.float64).reshape(-1) for layer in data["biases"]]
    return weights, biases


def float_forward(image, weights, biases):
    activations = []
    current = image.reshape(784, 1)
    for layer_no, (weight, bias) in enumerate(zip(weights, biases), start=1):
        z = weight.dot(current).reshape(-1) + bias
        current = sigmoid(z).reshape(-1, 1)
        activations.append(
            {
                "layer": layer_no,
                "z": z,
                "activation": current.reshape(-1),
            }
        )
    return activations


def read_mif_vector(path, bits=DATA_WIDTH):
    values = []
    for line in Path(path).read_text().splitlines():
        token = line.strip()
        if not token:
            continue
        values.append(twos_to_signed(int(token, 2), bits))
    return values


def load_sigmoid_lut(path):
    values = []
    for line in Path(path).read_text().splitlines():
        token = line.strip()
        if token:
            values.append(int(token, 2))
    if len(values) != 2**SIGMOID_SIZE:
        raise ValueError(f"{path} has {len(values)} LUT values")
    return values


def image_to_input_ints(image):
    frac_bits = DATA_WIDTH - INPUT_INT_WIDTH
    return [twos_to_signed(dto_uint(value, DATA_WIDTH, frac_bits), DATA_WIDTH) for value in image]


def rtl_forward(input_ints, rtl_dir):
    sigmoid_lut = load_sigmoid_lut(rtl_dir / "sigContent.mif")
    current = list(input_ints)
    layers = []
    for layer_no, neuron_count in enumerate(LAYER_NEURONS, start=1):
        out_signed = []
        out_unsigned = []
        sum_q11 = []
        sigmoid_index = []
        for neuron in range(neuron_count):
            weights = read_mif_vector(rtl_dir / f"w_{layer_no}_{neuron}.mif")
            if len(weights) != len(current):
                raise ValueError(
                    f"Layer {layer_no} neuron {neuron} has {len(weights)} weights, "
                    f"expected {len(current)}"
                )
            total = 0
            for value, weight in zip(current, weights):
                total = sat_add16(total, twos_to_signed(value * weight, 16))
            bias_values = read_mif_vector(rtl_dir / f"b_{layer_no}_{neuron}.mif")
            if len(bias_values) != 1:
                raise ValueError(f"Expected one bias in b_{layer_no}_{neuron}.mif")
            total = sat_add16(total, twos_to_signed(bias_values[0] << DATA_WIDTH, 16))
            index = total >> (2 * DATA_WIDTH - SIGMOID_SIZE)
            index = max(-(2 ** (SIGMOID_SIZE - 1)), min(2 ** (SIGMOID_SIZE - 1) - 1, index))
            unsigned = sigmoid_lut[index + 2 ** (SIGMOID_SIZE - 1)]
            signed = twos_to_signed(unsigned, DATA_WIDTH)
            sum_q11.append(total)
            sigmoid_index.append(index)
            out_unsigned.append(unsigned)
            out_signed.append(signed)
        layers.append(
            {
                "layer": layer_no,
                "sum_q11": sum_q11,
                "sigmoid_index": sigmoid_index,
                "signed": out_signed,
                "unsigned": out_unsigned,
            }
        )
        current = out_signed
    return layers


def write_float_layers(layers, out_dir):
    for layer in layers:
        path = out_dir / f"layer{layer['layer']}_float.csv"
        with path.open("w", newline="") as handle:
            writer = csv.writer(handle)
            writer.writerow(["neuron", "z", "activation"])
            for idx, (z_value, act_value) in enumerate(zip(layer["z"], layer["activation"])):
                writer.writerow([idx, f"{z_value:.12g}", f"{act_value:.12g}"])


def write_rtl_layers(layers, out_dir):
    for layer in layers:
        layer_no = layer["layer"]
        int_path = out_dir / f"layer{layer_no}_rtl_int.txt"
        int_path.write_text(" ".join(str(value) for value in layer["signed"]) + "\n")
        csv_path = out_dir / f"layer{layer_no}_rtl.csv"
        with csv_path.open("w", newline="") as handle:
            writer = csv.writer(handle)
            writer.writerow(["neuron", "sum_q11", "sigmoid_index", "signed", "unsigned", "binary"])
            for idx, values in enumerate(
                zip(layer["sum_q11"], layer["sigmoid_index"], layer["signed"], layer["unsigned"])
            ):
                sum_q11, index, signed, unsigned = values
                writer.writerow([idx, sum_q11, index, signed, unsigned, format(unsigned, "08b")])


def select_layers(layer_numbers):
    if not layer_numbers:
        return set(LAYER_CHOICES)
    return set(layer_numbers)


def print_rows(header, rows, show):
    print(",".join(header))
    limit = len(rows) if show == 0 else min(show, len(rows))
    for row in rows[:limit]:
        print(",".join(str(value) for value in row))
    if limit < len(rows):
        print(f"... {len(rows) - limit} more")


def print_layer_values(float_layers, rtl_layers, layer_numbers, view, show):
    selected = select_layers(layer_numbers)
    float_by_layer = {layer["layer"]: layer for layer in float_layers}
    rtl_by_layer = {layer["layer"]: layer for layer in rtl_layers}

    for layer_no in LAYER_CHOICES:
        if layer_no not in selected:
            continue

        if view in ("float", "both"):
            layer = float_by_layer[layer_no]
            rows = [
                (idx, f"{z_value:.12g}", f"{act_value:.12g}")
                for idx, (z_value, act_value) in enumerate(zip(layer["z"], layer["activation"]))
            ]
            print(f"\n[float] layer={layer_no} count={len(rows)}")
            print_rows(("neuron", "z", "activation"), rows, show)

        if view in ("rtl", "both"):
            layer = rtl_by_layer[layer_no]
            rows = []
            for idx, values in enumerate(
                zip(layer["sum_q11"], layer["sigmoid_index"], layer["signed"], layer["unsigned"])
            ):
                sum_q11, index, signed, unsigned = values
                rows.append((idx, sum_q11, index, signed, unsigned, format(unsigned, "08b")))
            print(f"\n[rtl] layer={layer_no} count={len(rows)}")
            print_rows(("neuron", "sum_q11", "sigmoid_index", "signed", "unsigned", "binary"), rows, show)


def parse_args():
    parser = argparse.ArgumentParser(description="Dump per-layer golden values for the MNIST zynet model.")
    parser.add_argument("--weights", default=ROOT / "data" / "WeightsAndBiases.txt", type=Path)
    parser.add_argument("--rtl-dir", default=ROOT / "rtl", type=Path)
    parser.add_argument("--out-dir", default=ROOT / "dumps" / "golden", type=Path)
    parser.add_argument("--input-csv", type=Path)
    parser.add_argument("--input-bin", type=Path)
    parser.add_argument("--mnist-index", type=int)
    parser.add_argument("--mnist-pkl", default=ROOT / "data" / "mnist.pkl.gz", type=Path)
    parser.add_argument("--digit", type=int, default=0, help="Use data/mnist_digits_0_to_9/digit_N.csv")
    parser.add_argument("--print-layers", action="store_true", help="Print selected layer values to stdout.")
    parser.add_argument("--layer", type=int, choices=LAYER_CHOICES, action="append", help="Layer to print. Repeatable.")
    parser.add_argument("--view", choices=("float", "rtl", "both"), default="both", help="Layer value view to print.")
    parser.add_argument("--show", type=int, default=0, help="Rows per printed layer. Use 0 to show all rows.")
    return parser.parse_args()


def main():
    args = parse_args()
    if args.show < 0:
        raise SystemExit("--show must be 0 or greater")

    args.out_dir.mkdir(parents=True, exist_ok=True)

    label = None
    input_ints = None
    if args.input_bin:
        input_ints = load_input_bin(args.input_bin)
        image = np.asarray([value / float(2 ** (DATA_WIDTH - INPUT_INT_WIDTH)) for value in input_ints])
    elif args.input_csv:
        image = load_input_csv(args.input_csv)
    elif args.mnist_index is not None:
        image, label = load_input_mnist(args.mnist_pkl, args.mnist_index)
    else:
        image = load_input_csv(ROOT / "data" / "mnist_digits_0_to_9" / f"digit_{args.digit}.csv")

    weights, biases = load_weights(args.weights)
    float_layers = float_forward(image, weights, biases)
    if input_ints is None:
        input_ints = image_to_input_ints(image)
    rtl_layers = rtl_forward(input_ints, args.rtl_dir)

    write_float_layers(float_layers, args.out_dir)
    write_rtl_layers(rtl_layers, args.out_dir)

    if args.print_layers:
        print_layer_values(float_layers, rtl_layers, args.layer, args.view, args.show)

    summary = {
        "label": label,
        "float_prediction": int(np.argmax(float_layers[-1]["activation"])),
        "rtl_prediction": int(np.argmax(rtl_layers[-1]["signed"])),
        "out_dir": str(args.out_dir),
    }
    (args.out_dir / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
