# Golden Layer Compare Bundle

This folder is a trimmed copy of the MNIST zynet project pieces needed for
golden per-layer comparison. Vivado build caches and large simulation outputs
were left out.

## Layout

- `golden/`: original Python model/training/export helpers and zynet generator code
- `data/WeightsAndBiases.txt`: trained floating-point weights and biases
- `data/mnist.pkl.gz`: MNIST dataset used by the original scripts
- `data/mnist_digits_0_to_9/`: one CSV input sample per digit
- `rtl/`: generated RTL plus `.mif` weights, biases, and sigmoid LUT
- `tb/top_sim.v`: testbench with layer-output debug prints
- `tools/dump_golden_layers.py`: creates golden layer dumps
- `tools/compare_layer_dump.py`: compares target dumps against golden dumps
- `dumps/golden/`: generated golden output location
- `dumps/target/`: place target/NPU/RTL layer dumps here

## Generate Golden Dumps

From this folder:

```bash
python3 tools/dump_golden_layers.py --digit 0
```

Outputs:

- `dumps/golden/layer1_float.csv`, `layer2_float.csv`, `layer3_float.csv`
- `dumps/golden/layer1_rtl.csv`, `layer2_rtl.csv`, `layer3_rtl.csv`
- `dumps/golden/layer1_rtl_int.txt`, `layer2_rtl_int.txt`, `layer3_rtl_int.txt`
- `dumps/golden/summary.json`

The `*_float.csv` files are Python floating-point golden values from
`WeightsAndBiases.txt`. The `*_rtl_int.txt` files are 8-bit fixed-point values
computed from the copied RTL `.mif` files and `sigContent.mif`, so these are the
better reference for Verilog/NPU integer layer dumps.

## Inspect Golden Layer Values

To print the Python golden model layer values directly while generating the
dump files:

```bash
python3 tools/dump_golden_layers.py --digit 0 --print-layers --view float
```

Print a specific layer, including both floating-point and RTL-style fixed-point
golden values:

```bash
python3 tools/dump_golden_layers.py --digit 0 --print-layers --layer 2 --view both
```

Use `--show N` to limit rows per layer, or `--show 0` to print every neuron.

## Compare A Target Vector

Put a target layer vector in `dumps/target/layer1.txt`, then run:

```bash
python3 tools/compare_layer_dump.py --layer 1 --target dumps/target/layer1.txt
```

The target file can contain whitespace/comma separated decimal values or 8-bit
binary values.

## Compare Directly From XSIM Log

If the log contains the `[Ref] Layer N Calculation Complete!` blocks from
`tb/top_sim.v`, compare without manually extracting the vector:

```bash
python3 tools/compare_layer_dump.py --layer 1 --xsim-log path/to/xsim.log
```

Use `--sample N` if the log has multiple samples and you want a specific one.
