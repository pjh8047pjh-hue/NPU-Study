from pathlib import Path
import csv
import gzip
import pickle
import warnings

import numpy as np
from PIL import Image


SCRIPT_DIR = Path(__file__).resolve().parent
DATASET_PATH = SCRIPT_DIR / "mnist.pkl.gz"
OUTPUT_DIR = SCRIPT_DIR / "mnist_digits_0_to_9"
DATA_WIDTH = 8
INT_SIZE = 1


def decimal_to_binary(value, data_width=DATA_WIDTH, frac_bits=DATA_WIDTH - INT_SIZE):
    if value >= 0:
        decimal_value = int(value * (2**frac_bits))
    else:
        scaled = int(-value * (2**frac_bits))
        decimal_value = 0 if scaled == 0 else 2**data_width - scaled
    return format(decimal_value, f"0{data_width}b")


def load_mnist():
    with gzip.open(DATASET_PATH, "rb") as dataset_file:
        with warnings.catch_warnings():
            warnings.filterwarnings(
                "ignore",
                message=".*align should be passed as Python or NumPy boolean.*",
            )
            return pickle.load(dataset_file, encoding="latin1")


def first_sample_per_digit(images, labels):
    samples = {}
    for index, label in enumerate(labels):
        digit = int(label)
        if digit not in samples:
            samples[digit] = (index, images[index])
        if len(samples) == 10:
            break
    missing = sorted(set(range(10)) - set(samples))
    if missing:
        raise RuntimeError(f"Missing MNIST digit samples: {missing}")
    return samples


def write_manifest(rows):
    with (OUTPUT_DIR / "manifest.csv").open("w", newline="") as manifest_file:
        writer = csv.DictWriter(
            manifest_file,
            fieldnames=["digit", "mnist_test_index", "png", "csv", "binary_txt"],
        )
        writer.writeheader()
        writer.writerows(rows)


def export_samples():
    _, _, test_data = load_mnist()
    images, labels = test_data
    samples = first_sample_per_digit(images, labels)

    OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
    manifest_rows = []

    for digit in range(10):
        mnist_index, flat_image = samples[digit]
        image_28x28 = np.reshape(flat_image, (28, 28))

        png_name = f"digit_{digit}.png"
        csv_name = f"digit_{digit}.csv"
        binary_name = f"digit_{digit}_binary.txt"

        Image.fromarray((image_28x28 * 255).astype(np.uint8), mode="L").save(
            OUTPUT_DIR / png_name
        )
        np.savetxt(OUTPUT_DIR / csv_name, image_28x28, delimiter=",", fmt="%.8f")

        with (OUTPUT_DIR / binary_name).open("w") as binary_file:
            for pixel in flat_image:
                binary_file.write(decimal_to_binary(float(pixel)) + "\n")
            binary_file.write(decimal_to_binary(digit, frac_bits=0) + "\n")

        manifest_rows.append(
            {
                "digit": digit,
                "mnist_test_index": mnist_index,
                "png": png_name,
                "csv": csv_name,
                "binary_txt": binary_name,
            }
        )

    write_manifest(manifest_rows)
    print(f"Exported digits 0-9 to {OUTPUT_DIR}")


if __name__ == "__main__":
    export_samples()
